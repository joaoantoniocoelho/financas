<div align="center">
  <img src="Resources/AppIcon.png" alt="Tostão, the app's agent: a furry orange square with two small eyes" width="128" height="128">
  <h1>Tostão</h1>
  <p><strong>Your money, with clarity.</strong></p>
  <p><sub>The app is named after its agent. The repository, the code and the server keep the name Finanças.</sub></p>
  <p>A native app to organize your month, track expenses, and plan what comes next.<br>No account. Your data stays on your Mac and iPhone, or on a server you run yourself.</p>
  <p>
    <img src="https://img.shields.io/badge/macOS-14%2B-184D3D?style=flat-square" alt="macOS 14 or later">
    <img src="https://img.shields.io/badge/iOS-17%2B-184D3D?style=flat-square" alt="iOS 17 or later">
    <img src="https://img.shields.io/badge/interface-SwiftUI-184D3D?style=flat-square" alt="SwiftUI interface">
    <img src="https://img.shields.io/badge/data-local_SQLite-184D3D?style=flat-square" alt="Data in local SQLite">
  </p>
  <p><a href="#your-month-in-one-place">Features</a> · <a href="#chat-with-your-agent">Chat</a> · <a href="#start-here">How to run</a> · <a href="#build-the-app">Build</a> · <a href="#iphone">iPhone</a> · <a href="#your-data">Data and backup</a></p>
</div>

<p align="center">
  <img src="docs/images/ios-screens.png" alt="Finanças on the iPhone: summary, outflows, income and investments screens" width="900">
</p>

<p align="center">
  <img src="docs/images/macos-resumo.png" alt="Finanças on the Mac: the summary screen with the current balance, pending payments, expected income and spending by category" width="900">
</p>
---

## Your month in one place

| Area | What you track |
| --- | --- |
| **Summary** | A greeting with the one thing that needs attention today, current balance, pending payments, card bill, expected salary, and spending by category. |
| **Expenses** | Recurring expenses, organized by category and copied into new months. |
| **Outflows** | One-off purchases and payments, with status filters. |
| **Income** | Salaries, extra income, and the next expected fixed income. |
| **Investments** | Funds, goals, contributions, withdrawals, and emergency reserve coverage. Euro balances stay in euros on their own page. |
| **Settings** | Your name for the greeting, recurrences, local files, backup import or export, and the optional server. |

### Chat with your agent

With the optional server and an agent behind it, you can write to the agent from inside the app: `gastei 40 no mercado no pix`, or `quanto sobrou este mês?`. The app is called **Tostão** on the home screen and in the Dock, after the agent. On the iPhone it opens on the agent: a greeting, the one thing worth knowing today, the month at a glance and the conversation, with **minhas finanças** to uncover the rest. The microphone beside the field turns speech into text with the system's recognizer for Brazilian Portuguese, on the device when the system supports it. From any other screen, the line at the bottom brings the agent back, with the add button beside it for recording by hand; the summary also offers a few questions one tap away. The Mac opens on the agent too: **tostão** is the first item of the sidebar, with the greeting, the month at a glance and the conversation in the window; on the other screens a line in the lower-right corner opens the conversation in a small panel without leaving them. All of it only appears when the app is connected to a server that has the chat configured; without one, the add button is what is left.

A message goes to the Finanças server, which wakes the agent; the agent reads it, does what was asked through the same API every client uses, and answers. Each message starts a new run of the agent, so expect an answer in tens of seconds rather than at once. The app asks for it while the chat is open and, when it arrives, refreshes the data so a new expense shows up without leaving the screen. With amounts hidden, the numbers inside messages are hidden too. See [the chat in the server guide](docs/server.md#chat).

### Always close at hand

Click the Finanças symbol in the menu bar to check your balance, pending payments, card bill, and next fixed income. You can also record an outflow or income there.

**Open Finanças** takes you to the full window. Closing the window keeps the menu bar panel available; to quit the app, choose **Quit Finanças** from the panel menu.

### An interface with room to breathe

Large serif numbers, a background with warm light, and controls in glass floating above the content. The look follows the [apps pessoais design system](https://claude.ai/artifact/KsPg3CXBCSN3L1pZmLp2qJ), where orange is this app's color. On iOS and macOS 26 or later, controls use native Liquid Glass; earlier versions use translucent materials. Anything worth reading stays on quieter tiles, not on glass.

The app respects the system's **Reduce transparency** preference. The eye button, available in the window and the menu bar panel, lets you hide amounts.

## Start here

To run the app, you need **macOS 14 or later**. To compile the current code, use **Xcode 26 or later**, with the macOS 26 SDK and command line tools selected.

From the project root:

```bash
swift run Financas
```

You can also open `Package.swift` in Xcode, select the **Financas** scheme, and press **⌘R**.

## Build the app

The script compiles the production version, includes the icon, and creates a locally signed app:

```bash
./scripts/build-app.sh
```

The result is at **`dist/Tostão.app`**. To open it:

```bash
open dist/Tostão.app
```

To build only the executable:

```bash
swift build -c release
```

It will be at `.build/release/Financas`. Distribution to other Macs requires proper signing and notarization; the script uses an *ad hoc* signature for local use.

## iPhone

The same sources also build an iOS app from `iOS/Financas.xcodeproj`. It shares every screen with the Mac, arranged for a phone: the screens (Summary, Outflows, Fixed, Income, Investments) are named along the top and swipe sideways, each one opens with its main figure, and whatever the screen can do sits in one **…** menu beside it. At the bottom, a line opens the conversation with the agent and a **+** button records by hand: an outflow, an income, a fixed expense or an investment movement. The month, the eye button and Settings are in the navigation bar, and forms open as glass bottom sheets.

The home screen widget, always dark, puts the agent first: in the medium size a line opens the conversation with Tostão and, under it, **Saída**, **Entrada** and **Resumo** open the app straight into the matching form or the summary; the small size is a single button into the conversation. It shows no amounts, so nothing about your money is visible on the home screen. The menu bar panel exists only on the Mac.

### Install from Xcode

1. Open `iOS/Financas.xcodeproj`.
2. In **Signing & Capabilities**, choose your team (a free Apple ID works). If the bundle identifier is taken, change it once and keep it: a new identifier means a new, empty app.
3. Connect the iPhone, enable **Developer Mode** on it, and press **⌘R**.

With a free account the signature expires after 7 days: the app stops opening, but its data stays on the phone. Running it again from Xcode updates it in place and keeps the data. **Deleting the app deletes its database.**

### Install with SideStore or AltStore

To avoid rebuilding every week, build an unsigned package and let SideStore or AltStore sign and refresh it on the phone:

```bash
./scripts/build-ipa.sh
```

The result is at **`dist/Financas.ipa`**. These tools register their own copy of the app, so move your data with a backup: export it from the old copy, then import it into the new one.

### Moving data between devices

By default the Mac and the iPhone keep separate databases; nothing is synced. To copy one to the other, use **Settings → Backup**: export on one device, send the file with AirDrop or iCloud Drive, and import it on the other. Importing replaces all data on that device.

### One database for every device

To have the iPhone, the Mac and your agents see the same data, run the optional server and connect each device in **Settings → Servidor**. The database then lives on the server; each device shows a copy of it and sends its changes there. Without a connection you can still look, but not record. Disconnecting returns a device to its own local database, which is never touched while the server is in use. See [The Finanças server](docs/server.md). To set the whole thing up again from nothing (server, apps, agent and chat), follow [AGENTS.md](AGENTS.md).

## How balances work

The current balance starts from the amount you enter and tracks completed transactions:

- Received income and withdrawals increase the account balance.
- Paid expenses and investment contributions decrease the balance.
- Pending entries or those still on the card bill do not affect the balance until paid.
- Paying off the card bill moves items from **On the bill** to **Paid**, without creating another expense.

Recurring expenses show their configured charge day in the fixed expenses screen. Card expenses remain **Pending** until you manually change them to **On the bill**; the app no longer moves them automatically when the charge day arrives. PIX, debit, and automatic debit also remain pending until payment is confirmed.

The emergency reserve is displayed in months of coverage, using the balance of the fund marked as the reserve and the selected month's fixed expenses.

## Your data

On the Mac, the SQLite database is at this path:

```text
~/Library/Application Support/Financas/financas.sqlite
```

On the iPhone, it lives inside the app's own storage. In **Settings**, you can export a backup, import a copy, or, on the Mac, reveal the file in Finder. **Importing replaces the current data.** The database and `.sqlite` backups are ignored by Git.

This is a personal project: the first launch creates the structure, default data, and funds with the opening balances defined in [`Database.swift`](Sources/FinancasCore/Database.swift). It does not create months or cash transactions. Review these values before using the project for your own finances.

## Development

Interface in **SwiftUI**, charts with **Swift Charts**, macOS integration through **AppKit**, and local persistence in **SQLite**.

The money rules live in `Sources/FinancasCore`, with no interface code, so the server in `Server/` runs exactly what the app runs. Every change to the data is a `Command`, applied to the local database or sent to the server.

```bash
swift test                    # the rules and the app
(cd Server && swift test)     # the server
```

On Linux only the rules and the server build. Pull requests run both, on Linux and on macOS, in the `verify` workflow.

To run the app against another database, for demos or screenshots, set `FINANCAS_DATABASE` to the path of a `.sqlite` file. Your real data is left untouched.

The icon is drawn in code. To regenerate the PNG and ICNS files used by the app:

```bash
swift scripts/generate-icon.swift
```

<div align="center">
  <br>
  <p><em>One month at a time.</em></p>
</div>
