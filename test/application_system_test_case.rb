require "test_helper"
require "socket"
require "fileutils"

class ApplicationSystemTestCase < ActiveSupport::TestCase
  include Rails.application.routes.url_helpers

  PORT = 3001
  DEFAULT_WAIT = 2

  class << self
    attr_accessor :server

    def host_ip
      Socket.ip_address_list.select(&:ipv4?).reject(&:ipv4_loopback?).first.ip_address
    end

    def base_url
      "http://#{host_ip}:#{PORT}"
    end

    def boot_server
      ApplicationSystemTestCase.server ||= begin
        server = Puma::Server.new(Rails.application)
        server.add_tcp_listener(host_ip, PORT)
        server.run(true)
        wait_for_port
        server
      end
    end

    private

    def wait_for_port
      40.times do
        begin
          TCPSocket.new(host_ip, PORT).close
          return
        rescue Errno::ECONNREFUSED
          sleep 0.25
        end
      end
      raise "Server not reachable on #{host_ip}:#{PORT}"
    end
  end

  def default_url_options
    { host: "#{self.class.host_ip}:#{PORT}", protocol: "http" }
  end

  setup do
    self.class.boot_server
    remote_url = ENV["SELENIUM_REMOTE_URL"]
    raise "SELENIUM_REMOTE_URL is not set: start the selenium service first" unless remote_url

    @driver = Selenium::WebDriver.for(
      :remote,
      url: remote_url,
      options: Selenium::WebDriver::Options.chrome
    )
    @driver.manage.window.resize_to(1360, 1000)
  end

  teardown do
    save_screenshot if failures.any? && @driver
    @driver&.quit
  end

  private

  def save_screenshot
    dir = Rails.root.join("tmp/screenshots")
    FileUtils.mkdir_p(dir)
    @driver.save_screenshot(dir.join("#{name}.png").to_s)
  rescue Selenium::WebDriver::Error::WebDriverError
    nil
  end

  def wait_for(timeout, message)
    Selenium::WebDriver::Wait.new(timeout: timeout, message: message).until { yield }
  rescue Selenium::WebDriver::Error::TimeoutError
    flunk("#{message} (waited #{timeout}s)")
  end

  def visit(target)
    url = target.to_s
    url = "#{self.class.base_url}#{url}" unless url.start_with?("http")
    @driver.navigate.to(url)
    @driver.execute_cdp("Page.bringToFront")
    wait_for_page_ready
  end

  def wait_for_page_ready
    wait_for(5, "Page JS not ready (Turbo/Bootstrap/Stimulus)") do
      @driver.execute_script(<<~JS)
        if (!window.Turbo || !window.bootstrap) return false;
        return Array.from(document.querySelectorAll('[data-controller]')).every(el => {
          const ids = el.getAttribute('data-controller').split(/\s+/)
          return window.Stimulus && ids.every(id =>
            window.Stimulus.getControllerForElementAndIdentifier(el, id))
        })
      JS
    end
  end

  def find(css, text: nil, wait: DEFAULT_WAIT)
    wait_for(wait, "Element not found: #{css}") do
      matching_elements(css, text).first
    end
  end

  def click_on(text)
    literal = xpath_literal(text)
    xpath = "//a[normalize-space(.)=#{literal}] | //button[normalize-space(.)=#{literal}]" \
            " | //input[@type='submit' and @value=#{literal}]"
    element = wait_for(DEFAULT_WAIT, "No link or button with text '#{text}'") do
      @driver.find_elements(xpath: xpath).select(&:displayed?).first
    end
    element.click
  end

  def fill_in(label, with:)
    field = field_by_label(label)
    field.clear
    field.send_keys(with.to_s)
  end

  def assert_field(label, with:)
    assert_equal with, field_by_label(label).attribute("value")
  end

  def field_by_label(label)
    literal = xpath_literal(label)
    label_el = wait_for(DEFAULT_WAIT, "Label '#{label}' not found") do
      @driver.find_elements(xpath: "//label[normalize-space(.)=#{literal}]").select(&:displayed?).first
    end
    field_id = label_el.attribute("for")
    field_id ? @driver.find_element(id: field_id) : label_el.find_element(xpath: ".//input | .//textarea")
  end

  def assert_text(text, wait: DEFAULT_WAIT)
    wait_for(wait, "Text '#{text}' not found") { page_text.include?(text) }
    assert page_text.include?(text), "Text '#{text}' not found in page"
  end

  def assert_no_text(text, wait: DEFAULT_WAIT)
    wait_for(wait, "Text '#{text}' still present") { !page_text.include?(text) }
    assert_not page_text.include?(text), "Text '#{text}' still present"
  end

  def assert_selector(css, text: nil, count: nil, wait: DEFAULT_WAIT)
    wait_for(wait, "Selector '#{css}' not found") do
      elements = matching_elements(css, text)
      count ? elements.size == count : elements.any?
    end
    elements = matching_elements(css, text)
    assert elements.any?, "Selector '#{css}' not found"
    assert_equal count, elements.size if count
  end

  def assert_no_selector(css, text: nil, wait: DEFAULT_WAIT)
    wait_for(wait, "Selector '#{css}' still present") { matching_elements(css, text).empty? }
    assert matching_elements(css, text).empty?, "Selector '#{css}' still present"
  end

  def assert_not_in_dom(css, wait: DEFAULT_WAIT)
    wait_for(wait, "Element '#{css}' still in DOM") { dom_elements(css).empty? }
    assert dom_elements(css).empty?, "Element '#{css}' still in DOM"
  end

  def within(css, text: nil)
    previous = @scope
    @scope = find(css, text: text)
    yield
  ensure
    @scope = previous
  end

  def execute_script(script)
    @driver.execute_script(script)
  end

  def evaluate_script(script)
    @driver.execute_script("return (#{script})")
  end

  def clipboard_value(wait: DEFAULT_WAIT)
    wait_for(wait, "Clipboard not populated") do
      evaluate_script("window._clipboard ? window._clipboard[0] : null")
    end
  end

  def accept_confirm
    attempts = 0
    begin
      attempts += 1
      yield
      Selenium::WebDriver::Wait.new(timeout: 5).until do
        begin
          @driver.switch_to.alert.accept
          true
        rescue Selenium::WebDriver::Error::NoSuchAlertError
          false
        end
      end
    rescue Selenium::WebDriver::Error::TimeoutError
      retry if attempts < 3
      flunk("No confirmation dialog after #{attempts} attempts")
    end
  end

  def dom_elements(css)
    (@scope || @driver).find_elements(css: css)
  rescue Selenium::WebDriver::Error::StaleElementReferenceError
    []
  end

  def matching_elements(css, text)
    scope = @scope || @driver
    elements = scope.find_elements(css: css).select(&:displayed?)
    text ? elements.select { |el| safe_text(el).include?(text) } : elements
  rescue Selenium::WebDriver::Error::StaleElementReferenceError
    []
  end

  def safe_text(element)
    element.text
  rescue Selenium::WebDriver::Error::StaleElementReferenceError
    ""
  end

  def page_text
    @driver.find_element(css: "body").text
  rescue Selenium::WebDriver::Error::StaleElementReferenceError,
         Selenium::WebDriver::Error::NoSuchElementError
    ""
  end

  def xpath_literal(text)
    "'#{text}'"
  end
end
