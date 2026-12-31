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
bin/verify-prod-image "$IMAGE"
```

**Risultato atteso:** `RESULT: all checks passed`. Il controllo automatico verifica cache, `public/packs`, asset compilati, entrypoint, `libyaml-dev` assente, `libyaml-0-2` presente, cronologia senza `build-essential` e assenza delle gem dei gruppi development/test.

## TP-02 — Avvio production e risposte HTTP

**Precondizione:** TP-01 superato e nessun container `pm-prod-slim-test` esistente.

### Preparazione dell'utente

**Azione:**

```bash
IMAGE=password-manager:prod-slim-amd64
docker run --rm --network password-manager_default \
  -e SECRET_KEY_BASE=dummy \
  -e MONGODB_HOST=mongo \
  -e MONGODB_DATABASE=password_manager_test \
  -e MONGODB_ROOT_PASSWORD=example \
  "$IMAGE" rails runner 'User.find_or_create_by!(email: "slim-smoke@example.com") { |user| user.name = "Slim Smoke"; user.password = "password123"; user.password_confirmation = "password123" }; puts "users=#{User.count}"'
```

**Risultato atteso:** `users` maggiore o uguale a 1. Questo rende deterministico il redirect di `/credentials`, senza modificare il codice applicativo.

### Avvio e richieste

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

IP=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' pm-prod-slim-test)
ready=0
for attempt in $(seq 1 30); do
  if curl -fsS -o /dev/null "http://$IP:3000/login"; then
    ready=1
    break
  fi
  if ! docker ps --format '{{.Names}}' | grep -qx pm-prod-slim-test; then
    break
  fi
  sleep 2
done
test "$ready" -eq 1

curl -sS -o /dev/null -w '%{http_code} %{content_type}\n' "http://$IP:3000/login"
curl -sS -o /dev/null -w '%{http_code} %{redirect_url}\n' "http://$IP:3000/credentials"
docker logs --tail 80 pm-prod-slim-test
```

**Risultato atteso:**

- `test "$ready" -eq 1` termina con codice 0;
- `/login` risponde `200` con `text/html; charset=utf-8`;
- `/credentials` risponde `302` con destinazione `/welcome`;
- il log mostra l'avvio di Puma senza errori.

### Effetto sugli indici

**Azione:**

```bash
INDEXES=$(docker compose exec -T mongo mongosh \
  -u root -p example --authenticationDatabase admin password_manager_test --quiet \
  --eval 'printjson(db.users.getIndexes()); printjson(db.credentials.getIndexes()); printjson(db.api_tokens.getIndexes())')
printf '%s\n' "$INDEXES"
printf '%s' "$INDEXES" | grep -q 'email_1'
printf '%s' "$INDEXES" | grep -q 'name_1_user_id_1'
printf '%s' "$INDEXES" | grep -q 'token_1'
```

**Risultato atteso:** tutti e tre i `grep` terminano con codice 0. Gli indici attesi sono `email_1`, `name_1_user_id_1` e `token_1`.

### Asset statico

**Azione:** copiare dalla risposta di `/login` il percorso di un file sotto `/assets/` e richiederlo con `curl`.

**Risultato atteso:** risposta `200` con contenuto non vuoto.

**Pulizia:** `docker stop pm-prod-slim-test`.

## TP-03 — Dimensioni

**Azione:**

```bash
docker image inspect password-manager:prod-slim-amd64 --format '{{.Size}}'
docker history --human password-manager:prod-slim-amd64
```

**Risultato atteso:** dimensione inferiore a 924.140.425 byte, valore della `1.1.2` amd64; registrare il valore esatto e i livelli principali.

## TP-04 — Build e prova arm64

**Precondizione:** l'utente ha mergiato la PR. Il merge non viene eseguito dall'agente.

**Azione:**

```bash
gh run list --workflow docker-build.yml --commit <SHA-DEL-MERGE> \
  --json databaseId,name,event,status,conclusion,headBranch,url
```

**Risultato atteso:** l'esecuzione su `master` è `completed/success`; anche l'esecuzione sul tag è `completed/success`, se il tag è già stato creato. Il workflow compila `linux/amd64,linux/arm64`, come in BilancioFamiliare.

**Prova opzionale sull'architettura arm64:** ripetere TP-02 con l'immagine arm64 soltanto in un ambiente autorizzato. Non usare SSH o hardware di produzione senza autorizzazione esplicita.
