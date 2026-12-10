# The Finanças server

Optional. Without it, each device keeps its own database, as before. With it, one database
lives on a server and the iPhone, the Mac and your agents all see the same data.

- Only the server writes to the database. Clients send it **commands**.
- The app reads from a **copy** of the database that it downloads and opens read-only.
- Without a connection the app still shows the last copy, but records nothing.

The money rules are the same code everywhere: [`Sources/FinancasCore`](../Sources/FinancasCore)
is used by the app and by the server.

## Running it

```bash
cp .env.example .env                 # then fill it in, see below
mkdir -p data                        # before the first start, as the user who runs compose
docker compose -f compose.prod.yaml up -d --build
```

Create `data` yourself: if Docker creates it, it belongs to root and the server, which runs
as your user, cannot write there and stops with a message saying so.

`compose.prod.yaml` starts the server and a Cloudflare Tunnel. No port is published on the
host: the tunnel is the only way in. Data lives in `./data` (`financas.sqlite` and `backups/`).

To try it on your own machine, without Docker or a tunnel:

```bash
cd Server
swift run financas-server keygen mac admin     # prints a key and its FINANCAS_CLIENTS entry
FINANCAS_DATABASE=/tmp/financas-dev.sqlite FINANCAS_CLIENTS='<entry>' swift run financas-server
```

Then, in the app, **Settings → Servidor**: address `http://localhost:8080` and the key.

### Configuration

| Variable | Meaning |
| --- | --- |
| `FINANCAS_CLIENTS` | Who may use the server: `name:role:sha256`, separated by commas. Required. |
| `FINANCAS_DATABASE` | Path of the SQLite file. Required. |
| `FINANCAS_BACKUP_DIR` | Where backups go. Default: `backups` beside the database. |
| `HOST`, `PORT` | Default `127.0.0.1` and `8080`. The image sets `0.0.0.0`. |
| `TZ` | Decides what "today" is. Production uses `America/Sao_Paulo`. |
| `TUNNEL_TOKEN` | The Cloudflare Tunnel token, read by `compose.prod.yaml`. |
| `FINANCAS_CHAT_WEBHOOK_URL` | Where the agent is told about a new chat message. Must be `https://`. Optional, see [Chat](#chat). |
| `FINANCAS_CHAT_WEBHOOK_SECRET` | The secret that signs that notice. Required together with the address. |
| `FINANCAS_CHAT_DATABASE` | Path of the chat's SQLite file. Default: `chat.sqlite` beside the database. |

The server refuses to start without at least one client, or with only one of the two chat
webhook variables.

## Keys

Two locks, on purpose:

1. **Cloudflare Access** in front of the tunnel, opened with a service token
   (`CF-Access-Client-Id` and `CF-Access-Client-Secret`). The server never sees a request
   that fails this one.
2. **One key per client**, sent as `Authorization: Bearer <key>`. The server stores only the
   SHA-256 of each key, so a leaked `.env` does not leak the keys.

Create a key:

```bash
docker compose -f compose.prod.yaml run --rm --no-deps server keygen iphone admin
```

It prints the key once, and the line to add to `FINANCAS_CLIENTS`. Give the key to the
client and keep it nowhere else. To cut a client off, remove its entry and restart.

| Role | Can do |
| --- | --- |
| `admin` | Everything. For the iPhone and the Mac. |
| `writer` | Record and read. Cannot delete a month, import a database or read the audit log. For an agent. |

In the app the keys are kept in the Keychain.

## API

Every route under `/v1` needs `Authorization: Bearer <key>`. Bodies and answers are JSON
unless noted. Dates are calendar days, `"2026-12-09"`, never instants.

| Route | Role | What it does |
| --- | --- | --- |
| `GET /health` | none | `{"status":"ok"}`. Says nothing about the data. |
| `GET /v1/version` | any | `{"version": 42}`: counts every change. |
| `GET /v1/snapshot` | any | The whole database as a SQLite file. `ETag` is the version; send it back in `If-None-Match` to get `304` when nothing changed. |
| `GET /v1/summary` | any | One month as JSON, with the same totals the app shows. `?month=<id>`, or the latest month. |
| `POST /v1/commands` | any | Applies one command. See below. |
| `GET /v1/audit` | admin | The latest changes, newest first. `?limit=50` (up to 500). |
| `POST /v1/import` | admin | Replaces all data with the SQLite file in the body. The server backs up first. |
| `GET /v1/chat/messages` | any | The conversation with the agent. See [Chat](#chat). |
| `POST /v1/chat/messages` | any | Adds a message to it. |

### Commands

```http
POST /v1/commands
Authorization: Bearer <key>
Idempotency-Key: 6f1c0e0a-…
Content-Type: application/json

{"type":"saveExpense","expense":{"description":"Mercado","amount":80,"paymentMethod":"pix","date":"2026-12-09"}}
```

The answer is what was recorded, as stored:

```json
{"version":43,"ids":[118],
 "expenses":[{"id":118,"monthID":7,"date":"2026-12-09","description":"Mercado","category":"Outros",
              "amount":80,"paymentMethod":"Débito/PIX","status":"Pago","notes":"","isRecurring":false,
              "includedInInitialBalance":false}],
 "month":{"id":7,"year":2026,"month":12,"initialBalance":1000,"currentBalance":920}}
```

A command is applied completely or not at all, together with its audit entry and the new version.

**`Idempotency-Key`** makes a retry safe. If the connection drops and the client sends the
same request again with the same key, the server returns the first answer and records
nothing new. The same key with a different request is refused with `409`. Always send one
when a program, not a person, decides to retry.

| `type` | Fields |
| --- | --- |
| `createNextMonth` | none. The month after the latest one; with no months yet, the month after the current one. |
| `createMonth` | `year`, `monthNumber` (1 to 12). That exact month, for instance the current one in an empty database. Refused when it already exists. |
| `updateMonth` | `month` |
| `deleteMonth` | `id` (admin only) |
| `saveIncome` | `income` |
| `deleteIncome` | `id` |
| `saveExpense` | `expense` |
| `saveExpenseBatch` | `expenses` (1 to 30, new entries only) |
| `deleteExpense` | `id` |
| `saveRecurring` | `recurring`, optional `addToMonthID` to book it in that month now |
| `deleteRecurring` | `id` |
| `syncRecurring` | `monthID` |
| `payInvoice` | `monthID` |
| `prepayInvoice` | `monthID`, `amount` |
| `saveInvestment` | `investment` |
| `deleteInvestment` | `id` |
| `saveInvestmentFund` | `fund` |
| `deleteInvestmentFund` | `id` |
| `saveInvestmentMovement` | `movement` |
| `deleteInvestmentMovement` | `id` |
| `setMonthlyInvestmentGoal` | `amount` |

A `save…` with `id` 0 or no `id` creates; with an `id` it changes that entry. Changing an
entry that no longer exists is refused, so a stale client cannot move a balance.

A new **expense** needs only `description`, `amount` and `paymentMethod`. Without `monthID`
it goes to the month of its `date`, or to the latest month when that month doesn't exist.
`paymentMethod` is `Cartão`, `Débito/PIX`, `Débito automático` or `Dinheiro`; `cartao`,
`pix`, `debito`, `automatico` and `dinheiro` are also understood. Anything else is refused
rather than guessed. A new card expense is stored as `Na fatura`; any other as `Pago`,
which lowers the balance.

The exact shape of each object is in [`Models.swift`](../Sources/FinancasCore/Models.swift).

### Refusals

```json
{"error":{"code":"rejected","message":"Esse valor passa do que falta pagar na fatura. Quer ajustar?"}}
```

| Status | `code` | Meaning |
| --- | --- | --- |
| 400 | `invalid_request` | The request could not be understood. The message names the field. |
| 401 | `unauthorized` | No key, or a key the server doesn't know. |
| 403 | `forbidden` | The key is valid but its role may not do this. |
| 409 | `key_reused` | The `Idempotency-Key` was already used for a different request. |
| 422 | `rejected` | A money rule said no. The message is written for the person using the app. |
| 429 | `rate_limited` | Too many chat messages in a minute. |
| 503 | `chat_unavailable` | The chat is not configured on this server. |

A `403` without this JSON shape comes from Cloudflare Access, not from the server.

## Chat

Optional. It lets the person write to their agent from inside the app and read the answer
there. The server keeps the conversation and tells the agent when there is something to read.

```
app                          server                              agent
1. POST message  ─────────▶  stores it
                             2. POST signed notice  ──────────▶  wakes up
                             3. GET pending         ◀──────────  reads the message, with its own key
                             4. POST answer         ◀──────────  answers
5. GET messages  ◀─────────  returns the answer
```

- **The notice carries no text.** It only says which message is new. The agent fetches the
  text from this server, so amounts never pass through the webhook service.
- **Who wrote a message comes from the key, never from the body.** An `admin` key (the
  iPhone, the Mac) writes as the person; a `writer` key writes as the agent. The agent may
  record expenses, so nobody but the person may speak as the person.
- **The app gets no new secret.** The signing secret lives only in the server's `.env`.

The conversation lives in its own file, `chat.sqlite`, beside the database. A message does
not move the data version, so no client downloads the database again because of it; it is
not in the audit log; and `POST /v1/import` leaves it alone. The text of a message is never
written to the server's log.

### A message

```json
{"id":42,"author":"user","client":"iphone","text":"quanto gastei em mercado?",
 "createdAt":"2026-12-10T14:03:22Z","replyTo":null,"answered":false,"notice":"delivered"}
```

| Field | Meaning |
| --- | --- |
| `id` | Grows with every message. Given by the server. |
| `author` | `user` when the key is `admin`, `agent` when it is `writer`. |
| `client` | The name of the key that sent it. |
| `text` | 1 to 4000 characters, without leading or trailing spaces. |
| `createdAt` | Server time, ISO 8601 in UTC. The one instant in this API; everything else is a calendar day. |
| `replyTo` | Agent messages only: the id of the person's message it answers. `null` when the agent speaks first. |
| `answered` | The person's messages only. `null` in an agent message. |
| `notice` | The person's messages only: `pending`, `delivered` or `failed`, the state of the notice to the agent. |

An answer with `replyTo: N` marks **every** message from the person with `id <= N` as
answered: the agent may answer two at once. A message sent while the agent was writing has a
larger id, stays pending and is handled in the next round.

### Routes

```http
POST /v1/chat/messages
Authorization: Bearer <key>
Idempotency-Key: 6f1c0e0a-…
Content-Type: application/json

{"text":"anotei: R$ 40 em Mercado, no PIX.","replyTo":41}
```

The answer is the stored message. `Idempotency-Key` is required here: the same key with the
same message returns the message already stored, and with a different one is refused with `409`.

| Case | Answer |
| --- | --- |
| An `admin` key sends `replyTo` | `400 invalid_request` |
| A `writer` key sends a `replyTo` that is not a message from the person | `422 rejected` |
| Empty text, or more than 4000 characters | `400 invalid_request` |
| More than 10 messages from the person in a minute | `429 rate_limited` |
| An `admin` key, with the chat not configured | `503 chat_unavailable` |

`GET /v1/chat/messages` answers `{"enabled": true, "messages": [ … ]}`, oldest first.
`enabled` says whether the webhook is configured.

| Query | Returns |
| --- | --- |
| none | The latest `limit` messages. |
| `?after=<id>` | Messages with a larger id. |
| `?pending=true` | Messages from the person that have no answer yet. |
| `limit` | Default 50, up to 200. |

### The notice

One `POST` per message from the person, to `FINANCAS_CHAT_WEBHOOK_URL`. A message from an
agent sends none.

```http
POST https://webhooks.example.com/v1/webhooks/<routine>
Content-Type: application/json
x-openbot-timestamp: 1796911402
x-openbot-delivery-id: chat-3f0c7e2a-5b1d-4c58-9a0e-7d2f4b6c8e10
x-openbot-signature: sha256=<hex>

{"type":"financas.chat","occurredAt":"2026-12-10T14:03:22Z","data":{"messageID":42}}
```

The signature is the HMAC-SHA256 of `<timestamp>.<delivery id>.<body>`, keyed by the secret's
UTF-8 text, in hex. The delivery id is random, stored with the message and reused on every
new attempt for it; the timestamp and the signature are made anew each time.

| Answer | What the server does |
| --- | --- |
| `2xx` | `notice` becomes `delivered`. |
| `408`, `429`, `5xx`, or no answer within 10 seconds | Tries again after 5 s, 30 s, 2 min, 10 min and 30 min, then gives up: `failed`. |
| Any other status | `failed` at once, with one line in the log (status and message id, nothing else). |

Attempts are kept in memory. When the server starts it sends again the notice of every
message from the person that is still unanswered and `pending`. A `failed` notice is not
sent again by itself: any new message makes the agent read everything that is pending.

Without the two webhook variables the chat is off: `GET` answers `enabled: false` and a
message from an `admin` key is refused with `503`. With only one of them the server does not
start.

## Backups

The server writes a consistent copy of the database to the backup folder when it starts and
every 24 hours after that, and keeps the 30 newest. The chat is copied on the same schedule,
as `chat-….sqlite`, with its own 30. Since updating the server restarts it,
every update begins with a fresh backup. An import makes one more, named
`…-antes-de-importar.sqlite`.

To restore one: stop the server, copy the backup over `data/financas.sqlite`, start it.

Backups live on the same disk as the database. Every connected device also holds a full
copy, and **Settings → Backup → exportar** saves it wherever you like.

## The audit log

Each change records who made it, the command and its result, in the same transaction as the
change. Nothing is undone automatically: find the entry in `GET /v1/audit`, then delete or
correct it by id, or restore a backup.

The log is a table in the same file, so it travels inside the copy every client downloads
and is replaced along with everything else by an import.

## Moving in

1. Start the server and create a key for the first device.
2. On the device that holds your data, **Settings → Servidor**: fill in the address and
   keys, then **conectar**. The device's own database is left untouched.
3. **enviar dados deste aparelho**: the server now holds that device's data.
4. Check the balances.
5. Connect the other devices and the agent.

**desconectar** returns a device to its own local database.
