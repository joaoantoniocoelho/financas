# Guide for agents working on this repository

Read this before changing anything or rebuilding the setup. It says what the system is, where
each part lives, what is **not** in the repository, and how to bring everything back after a
machine is wiped.

The repository is **public**. Real addresses, keys, secrets and amounts never go into code,
tests, commits, pull requests or issues. Every address in the docs is an example.

## What this is

A personal finance app for the iPhone and the Mac, called **Tostão** on screen (the code, the
repository and the server keep the older name, Finanças). The person talks to an AI agent, also
called Tostão, from inside the app; the agent reads and records the person's finances.

```
 iPhone / Mac app                Finanças server (VPS)                  Agent (OpenBot)
 ────────────────                ─────────────────────                  ───────────────
 reads a copy of the database ◀─ GET /v1/snapshot
 sends changes                ─▶ POST /v1/commands   ◀───────────────── records and reads, with its own key
 writes to the agent          ─▶ POST /v1/chat/messages
                                 signed notice (no text) ─────────────▶ a webhook routine wakes the agent
                                 GET /v1/chat/messages?pending=true ◀── the agent reads what is pending
                                 POST /v1/chat/messages (replyTo) ◀──── the agent answers
 shows the answer             ◀─ GET /v1/chat/messages?after=<id>
```

Three facts hold the design together:

- **Only the server writes to the database.** Apps and agents send commands; the app shows a
  read-only copy it downloads. Offline, the app shows the last copy and records nothing.
- **Who is speaking comes from the key.** An `admin` key (iPhone, Mac) is the person; a
  `writer` key is an agent. Nothing in a request body can change that.
- **The chat notice carries no text.** The webhook only says "message N is new". The agent
  fetches the text from the server with its own key.

## Where things live

| Part | Where | Notes |
| --- | --- | --- |
| Money rules | `Sources/FinancasCore` | Shared by the app and the server. |
| App (macOS and iOS) | `Sources/Financas` | SwiftUI. The iOS project is `iOS/Financas.xcodeproj`, which compiles these same folders. |
| Home screen widget | `iOS/Widget` | Separate target; holds its own copies of two fonts and of the agent's picture. |
| Server | `Server/` | A second Swift package (Hummingbird). Image built by `Server/Dockerfile`. |
| Production stack | `compose.prod.yaml`, `.env.example` | Server plus a Cloudflare Tunnel. |
| API and server reference | [`docs/server.md`](docs/server.md) | Routes, commands, the chat contract, backups. **Read it before touching the server or writing an agent client.** |
| CI | `.github/workflows/verify.yml` | Tests of both packages on Linux and macOS, plus an iOS build. |

Not in the repository, on purpose:

| Thing | Where it is |
| --- | --- |
| Production `.env` (client key hashes, tunnel token, webhook address and secret) | On the VPS, in the folder the stack runs from. Only the owner's user can read it. |
| The data (`financas.sqlite`, `chat.sqlite`, `backups/`) | `./data` beside `compose.prod.yaml` on the VPS. |
| Each device's client key and the Cloudflare Access service token | The device's Keychain. The server keeps only the SHA-256 of each client key. |
| The agent's own key | The agent's secret store in OpenBot. |
| The webhook routine and its signing secret | OpenBot, on the agent. |
| The agent's helper script and instructions (how it lists pending messages and answers) | With the agents on the VPS, outside this repository. The contract it follows is in `docs/server.md`, section **Chat**. |

## Rules for working here

- Work through pull requests. Merge only when the owner asks.
- Before opening one: `swift test` at the root and in `Server/`. CI runs both on Linux and macOS.
- Tests never open the real database and never call a real address.
- Never edit the production folder on the VPS by hand: code reaches it through `git pull`.
- No new paid service. The server stays behind the same Cloudflare Access; only the chat
  notice leaves the server for the internet.
- A secret never passes through a chat, a log or a commit. When one must be moved, move it
  machine to machine (clipboard to the `.env`, for instance) without printing it.
- The bundle identifier (`com.joaocoelho.financas` on iOS, `local.financas.app` on the Mac)
  stays. Changing it makes a new, empty app and orphans the Keychain entry.

## Rebuilding from nothing

Do the parts in this order. Each one ends with a check; do not go on while a check fails.

### 1. The server

On the VPS, as the user who will run it:

```bash
git clone <this repository> && cd <folder>
cp .env.example .env
mkdir -p data                       # yourself, or Docker creates it as root and the server cannot write
```

Fill in `.env`:

- `TUNNEL_TOKEN`: from the Cloudflare Tunnel that publishes the server. The tunnel's public
  hostname points at `http://server:8080`, and a Cloudflare Access application protects that
  hostname with a **service token** policy.
- `FINANCAS_CLIENTS`: one entry per client. Create each with

  ```bash
  docker compose -f compose.prod.yaml run --rm --no-deps server keygen <name> <admin|writer>
  ```

  It prints the key once and the entry to append. The usual set is `iphone` and `mac` as
  `admin`, and one `writer` for the agent. The key goes to that client and nowhere else.

Start it and check:

```bash
docker compose -f compose.prod.yaml up -d --build
docker compose -f compose.prod.yaml ps          # server: healthy
```

**Restoring the data** on a new VPS: with the server stopped, copy a backup to
`data/financas.sqlite` (and `data/chat.sqlite` for the conversation), then start it. Without a
server backup, any connected device holds a full copy: **Settings → Backup → exportar** on it,
then **importar** once the device is connected to the new server, or **enviar dados deste
aparelho**.

### 2. The apps

Mac:

```bash
./scripts/build-app.sh && open dist/Tostão.app
```

iPhone: open `iOS/Financas.xcodeproj`, pick the team in **Signing & Capabilities**, run on the
device (Developer Mode on). From a terminal, with the phone paired and unlocked:

```bash
xcodebuild build -project iOS/Financas.xcodeproj -scheme Financas -configuration Release \
  -destination 'id=<device id>' -derivedDataPath .build/ios-device -allowProvisioningUpdates
xcrun devicectl device install app --device <device id> \
  .build/ios-device/Build/Products/Release-iphoneos/Financas.app
```

`xcrun devicectl list devices` gives the id. Installing over the existing app keeps its data;
deleting the app deletes it.

Connect each app to the server in **Settings → Servidor**. The four values are the address,
this device's client key, and the Access service token's id and secret. To avoid typing them
on a phone, copy this JSON and tap **colar configuração**:

```json
{"address":"financas.example.com","clientKey":"<key>","accessClientID":"<id>.access","accessClientSecret":"<secret>"}
```

Check: **Settings → Servidor** says "atualizado às …", and the summary shows the same balance
on every device.

A device that was wiped has lost its key. Create a new one with `keygen`, replace that
client's entry in `FINANCAS_CLIENTS`, and restart the stack. The Access service token can be
reused if it is still known; otherwise make a new one in Cloudflare.

### 3. The agent

The agent needs three things:

1. **A `writer` key** for the server, kept in its secret store, plus the Access service token.
2. **A way to act on it**: the commands in `docs/server.md` to record and read, and for the
   chat: list `GET /v1/chat/messages?pending=true`, read history with `?after=` or no query,
   and answer with `POST /v1/chat/messages` and `replyTo` set to the newest pending id it
   handled. Every `POST` carries an `Idempotency-Key`.
3. **A webhook routine** that wakes it on a `financas.chat` event. In OpenBot: the agent's
   routines, a webhook routine, turned on. Its address goes in
   `FINANCAS_CHAT_WEBHOOK_URL`, and its signing secret in `FINANCAS_CHAT_WEBHOOK_SECRET`,
   quoted with single quotes in `.env`. Both variables or neither: with only one the server
   refuses to start.

After editing `.env`: `docker compose -f compose.prod.yaml up -d --force-recreate`.

Check, in this order:

- From inside the container the webhook host answers at all (any status is fine):
  `docker compose -f compose.prod.yaml exec server curl -sS -o /dev/null -w '%{http_code}\n' https://<webhook host>/`
- The app shows the agent: the iPhone opens on the agent's screen (from its second launch
  after connecting), and the Mac shows **tostão** at the top of the sidebar and opens on it.
- The person writes "gastei 20 no mercado no pix". Under the message the app says "enviada",
  then "tostão avisado"; within a minute or so the answer appears and the expense is in the
  list without restarting the app.

### 4. The widget and dictation

Nothing to configure. The widget ships inside the iOS app; add it from the home screen's
widget gallery. Dictation asks for the microphone and speech recognition the first time the
microphone button is used.

## When something does not work

| What you see | What it means | What to do |
| --- | --- | --- |
| The app shows no agent anywhere | The server answered `enabled: false`, or the app is not connected | Check both chat variables in `.env`, restart, reopen the app. |
| The message stays at "enviada" | The notice has not been accepted yet | Server log: a refused notice is one line with the status. `401` is a wrong secret or a clock more than 5 minutes off; `404` is a wrong address or a deleted routine. |
| "o tostão não foi avisado" | The notice was refused or gave up after its retries | Fix the cause above, then send any new message: the agent reads everything pending. |
| "tostão avisado" and no answer | The agent woke up but could not read or answer | Its key is missing from `FINANCAS_CLIENTS` or from its secret store, the routine is paused, or its script lacks the chat steps. |
| The server will not start | A message says why | Usual causes: no client in `FINANCAS_CLIENTS`, only one chat variable, or `./data` owned by root. |
| A `403` that is not JSON | Cloudflare Access refused the request before the server saw it | The service token is wrong or expired. |
| The Mac asks to use an item called `Financas.server` | The app is signed ad hoc, so every new build looks like a new app to the Keychain | Allow it. Denying makes the app start on its empty local database, as if it were not connected. |
| The app says "sem conexão · somente consulta" | It cannot reach the server | It keeps showing the last copy; tap the notice to try again. |

Useful looks at production, none of which print a secret:

```bash
docker compose -f compose.prod.yaml ps
docker compose -f compose.prod.yaml logs --since 1h server
grep -c '^FINANCAS_CHAT_WEBHOOK' .env                          # 2 when the chat is configured
grep -o '^FINANCAS_CLIENTS=.*' .env | tr ',' '\n' | cut -d: -f1,2 | sed 's/^FINANCAS_CLIENTS=//'   # names and roles only
```

## Things that are easy to get wrong

- **The app's name.** It is "Tostão" in `CFBundleDisplayName` (iOS project) and `CFBundleName`
  (`Resources/Info.plist`), and the Mac bundle is `dist/Tostão.app`. Module, target, scheme and
  executable are still `Financas`.
- **The icon.** `Resources/AppIcon.png`, `Resources/AppIcon.icns` and the iOS asset catalog were
  made from the agent's picture (`Sources/Financas/Art/tostao.png`). `scripts/generate-icon.swift`
  draws the older icon; running it would replace the current one.
- **The agent's picture exists twice**: `Sources/Financas/Art/tostao.png` for the app and
  `iOS/Widget/tostao.png` for the widget, which cannot read the app's files.
- **Whether there is an agent is learned late.** The server says so a moment after launch, so
  the iPhone remembers the last answer (`agentWasAvailable`) to decide what to open on.
- **The chat is not in the database.** It lives in `chat.sqlite`, survives an import, and is
  never stored on the device: the app keeps the conversation in memory.
- **New files in `Sources/Financas` and `iOS/Widget`** are picked up by the iOS project by
  folder; nothing needs to be added to the project file. New privacy texts do: they are
  `INFOPLIST_KEY_…` settings in the project and plain keys in `Resources/Info.plist`.
