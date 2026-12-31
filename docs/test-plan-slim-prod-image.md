# Test plan — Immagine Docker di produzione snellita

## Precondizioni

- Branch `chore/slim-prod-image` con la nuova `Dockerfile.prod`.
- Stack Docker Compose del progetto attivo, con MongoDB e Selenium.
- Nessun dato di produzione utilizzato: la prova usa il database `password_manager_test`.
- Immagine amd64 compilata con:

```bash
docker buildx build --file Dockerfile.prod --platform linux/amd64 \
  --tag password-manager:prod-slim-amd64 --load .
```

## TP-01 — Contenuto dell'immagine

**Precondizione:** immagine `password-manager:prod-slim-amd64` disponibile.

**Azione:**

```bash
IMAGE=password-manager:prod-slim-amd64
docker run --rm --read-only --network none --entrypoint /bin/sh "$IMAGE" -c \
  'test ! -e /usr/local/bundle/cache && test ! -e /password-manager/tmp/cache && test ! -e /password-manager/public/packs'
docker history --no-trunc --format '{{.CreatedBy}}' "$IMAGE" | grep build-essential
```

**Risultato atteso:** il primo comando termina con codice 0. Il secondo non stampa nulla: la toolchain è solo nello stadio di compilazione.

## TP-02 — Avvio production e risposte HTTP

**Precondizione:** TP-01 superato e nessuna container `pm-prod-slim-test` esistente.

**Azione:**

```bash
IMAGE=password-manager:prod-slim-amd64
docker run -d --rm --name pm-prod-slim-test \
  --network password-manager_default \
  -e SECRET_KEY_BASE=dummy \
  -e MONGODB_HOST=mongo \
  -e MONGODB_DATABASE=password_manager_test \
  -e MONGODB_ROOT_PASSWORD=example \
  -e RAILS_SERVE_STATIC_FILES=true \
  -e RAILS_LOG_TO_STDOUT=true \
  "$IMAGE" /password-manager/entrypoint.prod.sh

docker logs pm-prod-slim-test
IP=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' pm-prod-slim-test)
curl -sS -o /dev/null -w '%{http_code} %{content_type}\n' "http://$IP:3000/login"
curl -sS -o /dev/null -w '%{http_code} %{redirect_url}\n' "http://$IP:3000/credentials"
```

**Risultato atteso:**

- il log mostra `create_indexes` e l'avvio di Puma senza errori;
- `/login` risponde `200` con `text/html; charset=utf-8`;
- `/credentials` risponde `302` con destinazione `/welcome`.

**Azione asset:** copiare dalla risposta di `/login` il percorso di un file sotto `/assets/` e richiederlo con `curl`.

**Risultato atteso asset:** risposta `200` con contenuto non vuoto.

**Pulizia:** `docker stop pm-prod-slim-test`.

## TP-03 — Dimensioni

**Azione:**

```bash
docker image inspect password-manager:prod-slim-amd64 --format '{{.Size}}'
docker history --human password-manager:prod-slim-amd64
```

**Risultato atteso:** dimensione inferiore a 924.140.425 byte, valore della `1.1.2` amd64; registrare il valore esatto e i livelli principali.

## TP-04 — Build arm64

**Azione:**

```bash
docker buildx build --file Dockerfile.prod --platform linux/arm64 \
  --tag password-manager:prod-slim-arm64 --load .
```

**Risultato atteso:** build completata senza errori. Non avviare l'immagine arm64 sull'host amd64 e non usare hardware di produzione.
