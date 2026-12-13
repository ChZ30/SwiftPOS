# SwiftPOS

[![CI](https://github.com/ChZ30/SwiftPOS/actions/workflows/ci.yml/badge.svg)](https://github.com/ChZ30/SwiftPOS/actions/workflows/ci.yml)

A small-business point-of-sale and inventory system written in Swift with **Vapor 4**, **MySQL** ([MySQLKit](https://github.com/vapor/mysql-kit)) and **Leaf** templates.

Built as a portfolio project that goes beyond CRUD: it handles real shop concerns like stock locking, a stock ledger, discounts with role limits, VAT-inclusive pricing, receipts, an end-of-day cash count and reporting. The parts that matter most for money (overselling, voids, stock history) are covered by tests that run against a real database.

![Register](SwiftPOS/docs/screenshots/03-register.jpg)

## Live demo

**[swiftpos-y3mx.onrender.com](https://swiftpos-y3mx.onrender.com/)**

- Hosted on Render's free tier, so it **sleeps after 15 minutes without visitors**. The first load after that can take about a minute while it wakes up.
- Data lives in a free TiDB Cloud (MySQL-compatible) database, so it survives restarts.
- **Demo login:** it is shown under the sign-in form on the live site (the `demo` account). It can use every feature, including the dashboard, products, stock history, end of day, orders, voiding and reports. Adding staff, resetting passwords and removing people are turned off.
- The demo data is shared by all visitors and is reset from time to time, so it may look different from the screenshots below. The [user manual](#user-manual) shows every screen.
- The demo data is fake. Please don't enter real personal information.

## Contents

- [Live demo](#live-demo)
- [Tech stack](#tech-stack)
- [Features](#features)
- [Getting started](#getting-started)
- [Running the tests](#running-the-tests)
- [User manual](#user-manual)
- [Deployment](#deployment)
- [Engineering highlights](#engineering-highlights)
- [Configuration](#configuration)
- [Project layout](#project-layout)
- [Known limitations](#known-limitations)
- [Roadmap](#roadmap)
- [How this was built](#how-this-was-built)
- [What I learned](#what-i-learned)
- [License](#license)

## Tech stack

| Layer | Choice |
|---|---|
| Language | Swift (swift-tools-version 5.9, built with the 6.0.2 toolchain) |
| Web framework | Vapor 4 |
| Templates | Leaf |
| Database | MySQL 8 via MySQLKit (pure Swift driver) |
| Auth | Cookie sessions, bcrypt password hashing |
| Tests | XCTest: unit tests, database tests against a real MySQL 8, and web tests that run the real app with XCTVapor |
| CI | GitHub Actions (debug and release builds, MySQL service, all tests) |
| Dev environment | GitHub Codespaces + Docker |
| Hosting | Render (Docker, free tier) + TiDB Cloud Starter (free MySQL-compatible database) |

## Features

**Register**
- Touch-friendly product grid with category chips and instant search
- Barcode-scanner friendly: type or scan a SKU and press Enter to add it
- Quantity steppers that respect live stock
- Discounts (percent or fixed peso) with a role-based limit (cashiers 10%, admins 100%)
- VAT-inclusive pricing (default 12%), shown on the receipt
- Cash (quick-tender buttons and change), Card and GCash payments
- Printable receipts with order numbers like `SP-000042`

**Back office (admin)**
- Dashboard: today / 7-day sales, estimated profit, best sellers, low-stock alerts, recent orders
- Products: SKU, category, price, cost, margin, stock, low-stock threshold, restock and remove, archive / restore / delete, category management, unique names
- Stock history: a ledger of every stock change (opening stock, restock, removal, sale, void) with who did it and when
- Orders: filter by date and status; void an order and stock is restored automatically
- Reports: date range, payment-method split, top products, daily sales chart, CSV export
- End of day: the day's totals, a cash-drawer count (opening float, expected cash, counted cash, over / short) and a print view
- Staff: create cashiers/admins, reset passwords, remove accounts, with confirmation dialogs

**Phones and tablets**
- A top bar with a slide-in menu replaces the sidebar
- The register keeps the product grid on screen; the current sale opens as a bottom sheet from a bar that shows the item count and total
- Orders, Products and Staff turn into stacked cards instead of wide tables, and form fields are sized for touch

**Safety**
- Confirmation dialogs before voiding, clearing a sale, archiving, deleting, removing a category and changing accounts
- Signed out after a period of inactivity; sessions end when the account is removed, its role changes or its password is reset
- In production the app refuses to start with a missing or well-known admin password
- After 5 wrong passwords for an account, sign-in for it is refused for 10 minutes
- The session cookie is HttpOnly and SameSite (and Secure in production)
- Every form and script request carries a security token, so another website cannot make a signed-in browser change anything

## Getting started

### Prerequisites

- A Swift toolchain (6.0.x used here) on Linux or macOS
- Docker, for MySQL

No `libmysqlclient-dev` is needed; MySQLKit is pure Swift.

### Quick start in GitHub Codespaces

These commands assume the repository is named `SwiftPOS`, so it lives in `/workspaces/SwiftPOS` and the app is in the `SwiftPOS` folder inside it. If yours has a different name, replace the first `SwiftPOS` in the paths with it.

**A. New Codespace** (first time, or after deleting the old one)

The Swift toolchain is not stored in git, so install it once per Codespace:

```bash
cd /workspaces/SwiftPOS
wget https://download.swift.org/swift-6.0.2-release/ubuntu2404/swift-6.0.2-RELEASE/swift-6.0.2-RELEASE-ubuntu24.04.tar.gz
tar xzf swift-6.0.2-RELEASE-ubuntu24.04.tar.gz
rm swift-6.0.2-RELEASE-ubuntu24.04.tar.gz
echo 'export PATH=/workspaces/SwiftPOS/swift-6.0.2-RELEASE-ubuntu24.04/usr/bin:$PATH' >> ~/.bashrc
source ~/.bashrc
swift --version        # should print Swift version 6.0.2
```

That is for Ubuntu 24.04. Check yours with `lsb_release -rs`; for 22.04, replace every `ubuntu2404` and `ubuntu24.04` with `ubuntu2204` and `ubuntu22.04`.

Then start MySQL and run the app:

```bash
docker start mysql-demo || docker run --name mysql-demo \
  -e MYSQL_ROOT_PASSWORD=secret -e MYSQL_DATABASE=testdb \
  -p 3306:3306 -d mysql:8.0
docker exec mysql-demo mysqladmin ping -u root -psecret   # repeat until "mysqld is alive"

cd /workspaces/SwiftPOS/SwiftPOS
ADMIN_PASSWORD='choose-a-strong-password' DEMO_PASSWORD='choose-a-demo-password' swift run
```

The first build takes a few minutes. Open port **8080** from the **Ports** tab (click *Add Port* and type `8080` if it is not listed), then sign in as `admin`.

**B. Returning to an existing Codespace** (you closed the tab or it timed out)

Your files, the Swift toolchain and the database container should still be there. Start MySQL again and run the app:

```bash
docker start mysql-demo
docker exec mysql-demo mysqladmin ping -u root -psecret   # repeat until "mysqld is alive"

cd /workspaces/SwiftPOS/SwiftPOS
swift run
```

No passwords are needed this time because the accounts already exist in the database. Stop the app with `Ctrl + C` when you are done. If a command is missing, follow part A instead.

The numbered steps below cover the same ground in more detail, and apply on any Linux or macOS machine.

### 1. Start MySQL

```bash
docker start mysql-demo || docker run --name mysql-demo \
  -e MYSQL_ROOT_PASSWORD=secret -e MYSQL_DATABASE=testdb \
  -p 3306:3306 -d mysql:8.0
```

Wait about 20 seconds, then check it is up:

```bash
docker exec mysql-demo mysqladmin ping -u root -psecret   # "mysqld is alive"
```

### 2. Run the app

From the repository root:

```bash
cd SwiftPOS        # the folder that contains Package.swift
swift build
swift run
```

The first build takes a few minutes while dependencies download. Open port **8080** (in Codespaces, click *Open in Browser* on the pop-up, or use the Ports tab).

### 3. Sign in

On first boot the app creates an `admin` account. Choose its password when you first run the app:

```bash
ADMIN_PASSWORD='choose-a-strong-password' swift run
```

Then sign in as `admin` with that password. The variable is only read when the account is created, so to change the password later use **Staff** > **Set**. Add other accounts (cashier or admin) from the same page.

To also create a `demo` account (full features, but no account changes), set `DEMO_PASSWORD` (at least 6 characters) before starting. When it is set, the sign-in page shows the demo login.

A sample `cashier` account is also created. Reset its password under **Staff**, or remove it, before exposing the app publicly. Never reuse a real password for a demo.

**Local vs production.** When you run `swift run` on your own machine the app uses its built-in demo passwords if you set none, which is fine locally but not for anything public. In production (the Docker image starts with `--env production`) the app **refuses to start** unless `ADMIN_PASSWORD` is at least 8 characters and not a well-known default. The sample cashier is only created in production if `CASHIER_PASSWORD` is also strong.

Tables and demo data (products, categories, users) are created automatically on first boot. The app uses its own tables (`pos_users`, `products`, `orders`, `stock_movements`, ...) and does not touch the old MySQLDemo tables. If the database already had products when stock history was added, each product's stock at that moment is recorded as its **Opening stock**.

### Troubleshooting

| Problem | Fix |
|---|---|
| `swift: command not found` | Run `source ~/.bashrc`. If it is still missing, install the toolchain (Codespaces part A above). |
| `No such container: mysql-demo` | The Codespace was rebuilt. Run the `docker run ...` command from part A to create it again. |
| `container with given ID already exists`, or `container name "/mysql-demo" is already in use` | Docker kept a broken copy of the container after the Codespace restarted. Delete it with `docker rm -f mysql-demo`, then run the `docker run ...` command from part A to create a fresh one. The local data is lost, which is fine for demo data. |
| App crashes at startup with `Connection refused` | MySQL is not running. Run `docker start mysql-demo` and wait for `mysqld is alive`. |
| `Address already in use` | Another copy is still running. Press `Ctrl + C` in its terminal, or run `pkill -f SwiftPOS`. |
| `Could not find Package.swift` | You are in the wrong folder. Run `cd /workspaces/SwiftPOS/SwiftPOS`, or find it with `find . -name Package.swift -not -path "*/.build/*"`. |
| Login fails against the local database after testing a hosted one | Clear the leftover settings: `unset DB_PASSWORD DB_HOST DB_PORT DB_USER DB_NAME DB_TLS`. |
| Build acting up | `swift package clean && rm -rf .build && swift build` |

---

## Running the tests

```bash
cd SwiftPOS
swift test
```

This runs the **unit tests** (money formatting and parsing, discount and VAT rules, name matching, form validation, roles, passwords, sessions, stock history labels, the cash-drawer maths). They need no database. The login lock rule is tested here too, using made-up clock times so the tests don't have to wait. In total there are 62 tests: 42 unit tests and 20 that need a MySQL database (10 database tests and 10 web tests).

The **database tests** and the **web tests** need a MySQL database. They are skipped unless `TEST_DB_HOST` is set:

```bash
docker exec mysql-demo mysql -uroot -psecret -e "CREATE DATABASE IF NOT EXISTS swiftpos_test"
TEST_DB_HOST=127.0.0.1 swift test
```

They check, among other things, that:
- two sales cannot both buy the last item, and 12 simultaneous sales of 5 items sell exactly 5
- a sale with one unavailable item changes nothing (all or nothing)
- a void puts stock back exactly once
- removing stock never goes below zero, and simultaneous restocks lose no update
- archived products cannot be restocked
- the stock history always adds up to the stock on the shelf

The **web tests** (XCTVapor) start the real app on the test database and use it like a browser. They check that:
- the login page loads, and signed-out visitors are sent to the login page
- admins and cashiers land on the right pages after signing in, and wrong passwords are refused
- a cashier gets a 403 (not allowed) on Products, Reports, Staff, Stock history and End of day, while an admin can open them
- a good sign-in clears the count of failed attempts
- five wrong passwords lock the account, even for the right password
- the session cookie is HttpOnly and SameSite
- a login, or any change, sent without the security token is refused and changes nothing, and the real log out button (which sends the token) works
- script requests, such as the register's checkout, need the token in a header

> **Warning:** each database test starts by deleting every table in the test database, so the database name must contain the word `test` (the tests refuse to run otherwise). Never point `TEST_DB_NAME` at real data.

| Variable | Default | Purpose |
|---|---|---|
| `TEST_DB_HOST` | not set (database tests skipped) | MySQL host for the database tests |
| `TEST_DB_PORT` | `3306` | MySQL port |
| `TEST_DB_USER` / `TEST_DB_PASSWORD` | `root` / `secret` | Credentials |
| `TEST_DB_NAME` | `swiftpos_test` | Must contain `test` |

**Continuous integration.** On every push and pull request, GitHub Actions builds a debug and a release binary (using the same Swift image and flags as the Dockerfile, so a release-only build error is caught before Render sees it), starts a MySQL 8 container and runs every test. Render deploys only after the checks pass.

---

## User manual

### 1. Signing in

![Login](SwiftPOS/docs/screenshots/01-login.jpg)

1. Open the app in your browser (port 8080).
2. Enter your **username** and **password**, then click **Sign in**. The eye icon shows or hides what you typed. On the live demo, the demo login is shown below the form.
3. Cashiers land on the register; admins and the demo account land on the dashboard.
4. Wrong credentials show an error message above the form. After 5 wrong passwords for the same username, that account cannot sign in for 10 minutes and the page says "Too many failed attempts". A correct sign-in clears the count, and other accounts are not affected.
5. If you leave the app idle for a long time (two hours by default) you are signed out and must sign in again. You are also signed out if your account was removed, its role changed or its password was reset.
6. To end your session, click **Log out** at the bottom of the left sidebar.

### 2. Navigating the app

The left sidebar is your main navigation:

| Menu item | Who sees it | What it is for |
|---|---|---|
| Dashboard | Admin | Shop performance at a glance |
| Point of Sale | Everyone | Ringing up sales |
| Orders | Everyone (cashiers see their own) | Past orders and receipts |
| Products | Admin | Catalogue and inventory |
| Stock history | Admin | Every stock change, with who and when |
| Reports | Admin | Sales analysis and CSV export |
| End of day | Admin | Daily totals and the cash-drawer count |
| Staff | Admin | User accounts |

Your name and role are shown at the bottom of the sidebar, above **Log out**.

**On a phone** the sidebar is replaced by a top bar with a menu button (three lines, top left). Tap it to open the menu; tap outside it, press `Esc` or choose a page to close it.

### 3. Dashboard (admin)

![Dashboard](SwiftPOS/docs/screenshots/02-dashboard.jpg)

The dashboard summarises how the shop is doing today and over the last 7 days:

- **Summary cards:** today's sales, last 7 days, estimated profit (after VAT and product cost) and the number of low-stock items
- **Sales, last 7 days:** a bar chart of daily sales
- **Best sellers:** top products by units sold
- **Needs restocking:** products at or below their low-stock threshold. Click **Manage** to go to Products
- **Recent orders:** the latest orders; click an order number to open its receipt. **All orders** opens the full list
- **Open register** (top right) jumps straight to the Point of Sale

### 4. Point of Sale (register)

![Register](SwiftPOS/docs/screenshots/03-register.jpg)

**Adding items**
1. Click a product tile to add it to **Current sale**. Tiles show the price and remaining stock.
2. Use the category chips (All items, Coffee, Meals, ...) to filter the grid.
3. Type in the search box, or scan a barcode and press **Enter**, to add by name or SKU. Press `/` to jump to the search box.
4. Use **-** and **+** in the cart to change quantities. You cannot add more than the available stock. Items with no stock are greyed out and marked **Out of stock**.
5. **Clear** empties the cart after you confirm in the dialog.

**Discounts**
1. Choose **Discount %** or a fixed amount from the dropdown and enter a value.
2. Cashiers are limited to 10%. Admins can go up to 100%. The server rejects anything above your limit.

**Taking payment**
1. Pick **Cash**, **Card** or **GCash**.
2. For cash, enter the amount received or use the quick buttons (**Exact** plus bill amounts at or above the total, for example ₱100/₱200/₱500/₱1000 for a ₱72 sale, or ₱500/₱1000 for a ₱312 sale). The change due is shown below.
3. Click **Charge**. A summary shows the items, discount, total, payment method and, for cash, the amount received and change. Nothing is saved until you click **Confirm sale**; **Back**, `Esc` or clicking outside cancels.
4. After you confirm, the sale is saved, stock is reduced, and the receipt opens.

The totals shown are for convenience only. Prices, discounts and VAT are recalculated on the server when you confirm.

**On a phone**, the products fill the screen. After you tap a product, a bar appears at the bottom with the item count and total (for example "3 items - View sale - ₱228.00"). Tap it to open **Current sale**, where you set the discount and payment and press **Charge**; **Close** puts the sale away without clearing it. Orders, Products and Staff show each row as a card, and other wide tables and charts scroll sideways inside their box.

### 5. Orders and receipts

![Orders](SwiftPOS/docs/screenshots/10-orders.jpg)

1. Open **Orders** to see past sales. It opens on today's date range.
2. Filter by **From** and **To** date and by **Status** (All, Completed, Voided), then click **Apply**.
3. Each row shows the order number, time, cashier, item count, payment method, total and status. Click an order number to open its receipt.

![Receipt](SwiftPOS/docs/screenshots/04-receipt.jpg)

4. The receipt shows items, subtotal, discount, total, amount tendered, change and the VAT included.
5. **Print receipt** prints just the receipt. **Back** returns to the order list.

**Voiding an order (admin)**

![Voided receipt](SwiftPOS/docs/screenshots/12-voided-receipt.jpg)

6. Click **Void order** on a receipt and confirm in the dialog. The order is cancelled and its items go back into stock automatically, with a line in the stock history.
7. The receipt is stamped **VOIDED** with the date and time, a confirmation message appears at the top, and the Void button is removed so it cannot be voided twice.
8. Voided orders are excluded from the dashboard, reports and the end-of-day totals.

### 6. Products (admin)

![Products](SwiftPOS/docs/screenshots/05-products.jpg)

- **Search** by product name or SKU. **Clear** resets the list.
- **New product** opens the form described below.
- The **Margin** column is calculated from price and cost.
- The **Stock** badge turns amber when stock is at or below the low-stock threshold, and red when it reaches zero.
- **Restock:** type a quantity (for example `10`) and click **Apply** to add that many units. Type a negative number (for example `-3`) to remove units; you cannot remove more than is on hand, and the box stops at that limit.
- **History** opens the stock history for that product.
- **Edit** changes a product's details. Stock is not edited there; use Restock so a sale made while the form is open is never overwritten.
- **Archive** hides a product from the register without deleting its sales history. An archived row is greyed out: it cannot be edited or restocked, but it can be **Restored**.
- **Delete** appears only on archived products and only works if the product was never sold. A product that appears on any past order (even a voided one) stays archived so receipts and reports keep working.
- Product names must be unique, ignoring capital letters and extra spaces, even if the SKU is different. Archived products count, so restore the old one instead of creating a duplicate.
- Archive, Restore, Delete and removing a category all ask for confirmation first.

**Adding a product**

![New product](SwiftPOS/docs/screenshots/11-new-product.jpg)

Click **New product** and fill in:

| Field | Notes |
|---|---|
| SKU / barcode | What a scanner types at the register |
| Product name | Shown on the product tile and receipt |
| Category | Defaults to *Uncategorized* |
| Selling price (₱) | Entered in pesos and includes VAT |
| Cost (₱) | Used for margin and estimated profit |
| Stock on hand | Starting quantity (only on the new-product form); recorded as the product's opening stock |
| Low-stock alert at | Defaults to 5; the stock badge turns amber at or below this number |

Click **Create product** to save, or **Cancel** to go back. If something is rejected (for example a duplicate name), the form reloads with what you typed and a message explaining why.

**Categories**

![Categories](SwiftPOS/docs/screenshots/06-categories.jpg)

At the bottom of the Products page, type a name and click **Add category** to create a new one. Category names must be unique, ignoring capital letters. The number beside each category is how many products use it. Click **x** to remove a category (after confirming); its products stay and become uncategorized.

### 7. Stock history (admin)

![Stock history](SwiftPOS/docs/screenshots/14-stock-history.jpg)

Every change to a product's stock leaves a line here, so you can always answer "where did these items go?".

- Filter by **From** and **To** date (the last 30 days by default) and by **Reason**: Opening stock, Restock, Stock removed, Sale or Voided order. The **History** button on a product shows only that product.
- Each line shows when, the product, the **Change** (green for more, red for less), the **Stock after** the change, the reason and who did it. Sales and voids link to the order.
- The history is written in the same database transaction as the stock change, so it can never disagree with the stock on the shelf. The latest 300 lines are shown.

### 8. Reports (admin)

![Reports](SwiftPOS/docs/screenshots/07-reports.jpg)

1. Choose a **From** and **To** date and click **Apply**.
2. The summary cards show gross sales, average order value, discounts given, VAT collected and estimated profit (sales minus VAT minus product cost). Voided orders are excluded.
3. **Daily sales** charts each day in the range.
4. **Export CSV** (top right) downloads the report data for use in Excel or Google Sheets.

![Payment methods and top products](SwiftPOS/docs/screenshots/08-reports-breakdown.jpg)

Scroll down for the **Payment methods** split (orders and totals per method) and the **Top products** table (units sold and revenue).

### 9. End of day (admin)

![End of day](SwiftPOS/docs/screenshots/15-end-of-day.jpg)

Use this at closing time. Pick a date (today by default).

1. The cards show the day's gross sales, items sold, discounts, VAT included and voided orders. Voided orders are not counted as sales.
2. **Payment methods** lists cash, card and GCash. Only cash goes in the drawer.
3. In **Cash drawer**, type the **opening float** (the cash you started the day with; leave it empty for zero). **Expected in drawer** is the float plus the day's cash sales.
4. Count the drawer and type the amount in **Counted cash**. **Difference** shows **Balanced**, **Over by** or **Short by** while you type. Only numbers and one decimal point are accepted.
5. Add an optional note (for example "Paid supplier ₱200 from the drawer") and click **Save count**. One count is kept per day; saving again replaces it and records who counted and when.
6. **Print** gives a clean page without the sidebar.

The server recalculates the expected amount from the database when you save; it never trusts the number on screen.

### 10. Staff (admin)

![Staff](SwiftPOS/docs/screenshots/09-staff.jpg)

- The table lists every account with its name, username, role and creation date.
- **Add a staff member:** enter a full name, username, password (at least 8 characters) and role (Cashier or Admin), then click **Add staff member**. The eye icon shows what you typed.
- **Reset password:** type a new password (at least 8 characters) in the row, click **Set** and confirm. That person is signed out of any open session.
- **Remove** deletes an account after you confirm. You cannot remove your own account (marked **You**), and people with sales on record cannot be removed.
- Roles: **Cashiers** can ring up sales (discounts up to 10%) and see their own orders. **Admins** can do everything. The **Demo** role can use every feature except account changes.

**Demo mode:** signed in as the demo account, the Staff page is view-only. The server rejects adding staff, resetting passwords and removing people, so the controls are hidden.

![Staff page in demo mode](SwiftPOS/docs/screenshots/13-staff-demo.jpg)

---

## Deployment

The live demo runs as a Docker container on Render, connected to a TiDB Cloud Starter database.

1. **Dockerfile** (in `SwiftPOS/`): multi-stage build. Swift compiles a statically linked release binary, and a slim Ubuntu image runs it with `Resources/` and `Public/`.
2. **Database:** create a free TiDB Cloud Starter (MySQL-compatible) instance. It requires TLS and uses port 4000, and the username includes an instance prefix (for example `abc123.root`).
3. **Render:** create a Web Service from this repository with the Docker runtime and **Root Directory** set to `SwiftPOS`.
4. **Environment variables** (set in Render, never committed):

| Variable | Value |
|---|---|
| `DB_HOST` | TiDB host |
| `DB_PORT` | `4000` |
| `DB_USER` | TiDB user, with prefix |
| `DB_PASSWORD` | TiDB password |
| `DB_NAME` | `test` |
| `DB_TLS` | `true` |
| `ADMIN_PASSWORD` | your private admin password (required in production; first boot only) |
| `CASHIER_PASSWORD` | a private password for the sample cashier (without a strong one it is not created) |
| `DEMO_PASSWORD` | the public demo password |
| `PORT` | `8080` |
| `BUSINESS_NAME` | shop name shown in the app |

5. On first boot the app creates its tables and demo data automatically. In Render, set auto-deploy to **After CI checks pass**, so a push to `main` deploys only when the GitHub Actions run is green.

To try the image locally against your own database:

```bash
docker build -t swiftpos .
docker run --rm --network host -e DB_PASSWORD=secret -e ADMIN_PASSWORD='choose-a-strong-password' swiftpos
```

**Resetting the demo data.** Because the demo is public, visitors can change products, void orders and so on. To restore a clean demo, run this in the database's SQL editor (database `test`), then redeploy the service:

```sql
DROP TABLE IF EXISTS stock_movements;
DROP TABLE IF EXISTS day_closings;
DROP TABLE IF EXISTS order_items;
DROP TABLE IF EXISTS orders;
DROP TABLE IF EXISTS products;
DROP TABLE IF EXISTS categories;
DROP TABLE IF EXISTS pos_users;
```

On the next start the app rebuilds the tables, the sample catalogue and the admin, cashier and demo accounts from the environment variables. The tables are dropped child-first because orders reference products and users.

**Notes from deploying to a MySQL-compatible database:** TiDB's SQL parser rejects expression defaults like `DEFAULT (UTC_TIMESTAMP())`, so the schema uses `DEFAULT CURRENT_TIMESTAMP`, which both MySQL and TiDB accept. TLS is opt-in through `DB_TLS=true` so local MySQL keeps working unchanged. TiDB can compare text with capital letters mattering, so name and category uniqueness is checked in the app (ignoring case) and not left to the database. The database tests run on MySQL 8, not on TiDB.

---

## Engineering highlights

- **Parameterised SQL everywhere.** The first version of this project built queries with string interpolation, which is vulnerable to SQL injection. That was rewritten.
- **bcrypt password hashing.** The first version stored plain-text passwords.
- **Money as integer centavos**, never floats, so totals never drift.
- **Transactional checkout, void and restock** using MySQL transactions with `SELECT ... FOR UPDATE` row locks, so two cashiers cannot oversell the last item and two restocks cannot overwrite each other.
- **A stock ledger.** Every stock change (opening, restock, removal, sale, void) writes a history line inside the same transaction, so the history always adds up to the stock on the shelf. A test checks this after a mix of operations.
- **Tests that hit a real database.** The race conditions that matter (last item, rushes of simultaneous sales, double voids, lost restocks) are tested against MySQL, locally and in CI.
- **CI that matches production.** GitHub Actions builds with the same Swift image and flags as the Dockerfile, runs a MySQL 8 service, and gates the Render deploy.
- **Dependency updates.** Dependabot opens weekly pull requests for outdated Swift packages and GitHub Actions. Each one runs the full CI before it can be merged.
- **Server-side pricing.** The browser sends only product ids and quantities; prices, discounts and VAT are computed on the server. The same goes for the end-of-day expected cash.
- **Role-based access control** (cashier vs admin) enforced in middleware, including API routes.
- **Sessions that notice change.** Every request re-checks the account: removing a person, changing their role or resetting their password ends their old sessions, and idle sessions expire.
- **Forged-request protection (CSRF).** Every form and script request carries a per-session token that the server checks, so another website cannot make a signed-in browser change anything. A refused request changes nothing and sends the person back with a note.
- **Safe defaults in production.** The app refuses to boot with a missing or well-known admin password.
- **Login protection.** After 5 wrong passwords an account cannot sign in for 10 minutes, and a good sign-in resets the count. Attempts are counted per username, in memory. Counting by visitor address would be easy to dodge, because behind Render's proxy the address can only be read from a header that anyone can fake.
- **Safer session cookie.** HttpOnly (scripts can't read it), SameSite Lax, and Secure in production.
- **Tests that run the app like a browser.** XCTVapor tests sign in, follow redirects and check access control. The two security tests were written before the fixes, to prove the gaps were real.
- **Line-item snapshots** (name, SKU, unit price, unit cost) so history stays correct after prices change, and delete is blocked for anything that was ever sold.
- **XSS-safe output.** Leaf auto-escapes, and the register builds its DOM with `textContent`. CSV exports guard against spreadsheet formula injection.
- **Server-enforced demo role.** The public demo account gets every admin feature but is blocked from account changes by middleware on the server, so hiding buttons is only a courtesy, not the protection.
- **Zero-setup database.** Tables and demo data are created automatically on first boot.

## Configuration

All settings are environment variables:

| Variable | Default | Purpose |
|---|---|---|
| `DB_HOST` / `DB_PORT` | `127.0.0.1` / `3306` | MySQL location |
| `DB_USER` / `DB_PASSWORD` / `DB_NAME` | `root` / `secret` / `testdb` | MySQL credentials |
| `DB_TLS` | off | Set to `true` to connect with TLS (required by hosted databases such as TiDB Cloud) |
| `BUSINESS_NAME` | `SwiftPOS Café` | Shown in the sidebar and on receipts |
| `TAX_RATE` | `12` | VAT percent (prices are VAT-inclusive) |
| `TZ_OFFSET` | `+08:00` | Shop timezone, used for "today", reports and end of day |
| `SESSION_IDLE_MINUTES` | `120` | Minutes of inactivity before sign-in is required again (`0` turns it off) |
| `ADMIN_PASSWORD` | built-in default (development only) | Password for the seeded admin (first boot only). **Required in production**; at least 8 characters and not a well-known default |
| `CASHIER_PASSWORD` | built-in default (development only) | Password for the sample cashier (first boot only). In production the account is created only if this is strong |
| `DEMO_PASSWORD` | not set | Creates a `demo` account (all features, no account changes) and shows its login on the sign-in page |

The settings used only by the tests (`TEST_DB_*`) are listed under [Running the tests](#running-the-tests).

Example: `BUSINESS_NAME="Kape Kita" TAX_RATE=12 swift run`

## Project layout

```
.github/workflows/ci.yml   (at the repository root) build + test on every push
.github/dependabot.yml     (at the repository root) weekly dependency update checks
LICENSE                    (at the repository root) MIT
SwiftPOS/
  Package.swift
  Dockerfile
  Sources/SwiftPOS/
    main.swift          entry point
    configure.swift     Leaf, sessions, MySQL pool, migrations
    Store.swift         queries + transactional checkout/void/restock
    StockHistory.swift  stock ledger helpers and the history page
    Closing.swift       end-of-day totals and cash-drawer maths
    Pricing.swift       discount and VAT rules
    SecretsPolicy.swift production password rules
    SessionGuard.swift  idle timeout and session checks
    LoginThrottle.swift login lock after repeated wrong passwords
    CSRF.swift          forged-request protection (token and middleware)
    PasswordRules.swift password length rule
    Models.swift        view/API models
    Web.swift           session user, middleware, page helpers, form parsing
    routes.swift        all routes, grouped by area
    Support.swift       money, dates, CSV, helpers
  Tests/SwiftPOSTests/  unit tests, database tests and web tests
  Resources/Views/      Leaf templates
  Public/css, js/       stylesheet and browser scripts (static files)
  docs/screenshots/     images used in this README
```

## Known limitations

- Sessions are stored in memory, so everyone is logged out when the server restarts or the free host wakes from sleep
- The live demo is shared: every visitor sees and changes the same data, and it is reset by hand
- The free hosting tier sleeps when idle, so the first request after a quiet period is slow
- The login lock counts failed attempts per username, in memory: a restart clears the counts, and someone who knows a username can lock that account for 10 minutes by guessing wrong on purpose
- Tests cover the business logic, the database transactions and the sign-in and access-control flow, but not every page, and the database and web tests run on MySQL, not TiDB
- Single branch and single till. The end-of-day count is for the whole shop, not per cashier, and there is no entry for cash paid out of the drawer (use the note)
- Voiding an order from an earlier day changes that day's figures, so an old end-of-day count can differ from the recalculated expected cash
- Receipts are for demonstration only and are not BIR-registered official receipts

## Roadmap

- [x] Demo role (all features except account and password changes)
- [x] Deploy a live demo (Render + TiDB Cloud)
- [x] Session idle timeout
- [x] Stock-movement history
- [x] Shift-style end-of-day cash count
- [x] Unit tests and database tests for pricing, discount limits and the oversell race
- [x] GitHub Actions CI (build, release build and tests)
- [x] HTTP-level tests with `XCTVapor` (sign-in, access control, session cookie)
- [x] Login lock after repeated wrong passwords, and a safer session cookie
- [x] CSRF tokens on every form and script request
- [ ] Per-address login limits (needs a proxy header that can be trusted)
- [ ] Cash paid-out entries and per-cashier shifts
- [ ] Refunds / partial returns
- [ ] Nightly automatic reset of the demo data
- [ ] Per-visitor isolated demo data
- [ ] Database-backed or Redis session store
- [ ] Customer records and loyalty points
- [ ] Split payments and tips
- [ ] docker-compose for one-command local setup (app + MySQL)

## How this was built

SwiftPOS was built with an AI coding assistant (Claude, by Anthropic) as a pair-programming and review partner. I say so openly because it is part of how I learn and work, and because a project is best judged on what it does and how it is checked.

My part was deciding what a small shop needs (the roles, the stock history, the end-of-day count), trying every screen on a laptop and a phone and reporting what was wrong (duplicate names, missing confirmations, layouts that broke on a phone), testing each change, and setting up and running the database, hosting and CI. The assistant drafted and explained code, suggested approaches such as transactions with row locks and session checks, and reviewed what I found. I treat its output like any other code: I read it, run it, and keep tests so that a change can be checked instead of trusted.

## What I learned

- **Code that works can still be unsafe.** The first version built SQL from strings and stored plain-text passwords. Rewriting it with parameterised queries and bcrypt showed me why those matter.
- **Two cashiers can race.** Selling the last item at the same moment needs a database transaction, a row lock and a test that really runs both sales at once.
- **Databases differ.** The same code behaved differently on TiDB than on MySQL (stricter SQL syntax, and text compared with capital letters mattering). I found that by deploying, so the differences are written down above.
- **Browsers cache.** A new stylesheet looked broken until a hard refresh, so asset links now carry a version number.
- **Details are the product.** Confirmation dialogs, clear error messages, singular and plural words and phone layouts took as long as some features, and they are what a user notices first.
- **Tests can find gaps before attackers do.** Writing the lock and cookie tests first showed that neither protection existed yet, and the fixes made them pass.
- **Automation catches mistakes.** CI builds a release binary and runs the tests before the deploy, so a broken change is stopped before it reaches the live site.

## License

[MIT](LICENSE). You are free to use and learn from the code; please keep the copyright notice.
