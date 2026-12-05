# SwiftPOS

A small-business point-of-sale and inventory system written in Swift with **Vapor 4**, **MySQL** ([MySQLKit](https://github.com/vapor/mysql-kit)) and **Leaf** templates.

Built as a portfolio project that goes beyond CRUD: it handles real shop concerns like stock locking, discounts with role limits, VAT-inclusive pricing, receipts and reporting.

![Register](docs/screenshots/03-register.jpg)

## Live demo

**[swiftpos-y3mx.onrender.com](https://swiftpos-y3mx.onrender.com/)**

- Hosted on Render's free tier, so it **sleeps after 15 minutes without visitors**. The first load after that can take about a minute while it wakes up.
- Data lives in a free TiDB Cloud (MySQL-compatible) database, so it survives restarts.
- **Demo login:** it is shown under the sign-in form on the live site (the `demo` account). It can use every feature, including the dashboard, products, orders, voiding and reports. Adding staff, resetting passwords and removing people are turned off.
- The demo data is shared by all visitors and is reset from time to time, so it may look different from the screenshots below. The [user manual](#user-manual) shows every screen.

## Contents

- [Live demo](#live-demo)
- [Tech stack](#tech-stack)
- [Features](#features)
- [Getting started](#getting-started)
- [User manual](#user-manual)
- [Deployment](#deployment)
- [Engineering highlights](#engineering-highlights)
- [Configuration](#configuration)
- [Project layout](#project-layout)
- [Known limitations](#known-limitations)
- [Roadmap](#roadmap)

## Tech stack

| Layer | Choice |
|---|---|
| Language | Swift (swift-tools-version 5.9, built with the 6.0.2 toolchain) |
| Web framework | Vapor 4 |
| Templates | Leaf |
| Database | MySQL 8 via MySQLKit (pure Swift driver) |
| Auth | Cookie sessions, bcrypt password hashing |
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
- Products: SKU, category, price, cost, margin, stock, low-stock threshold, quick restock, archive/restore, category management
- Orders: filter by date and status; void an order and stock is restored automatically
- Reports: date range, payment-method split, top products, daily sales chart, CSV export
- Staff: create cashiers/admins, reset passwords, remove accounts

## Getting started

### Prerequisites

- A Swift toolchain (6.0.x used here) on Linux or macOS
- Docker, for MySQL

No `libmysqlclient-dev` is needed; MySQLKit is pure Swift.

### Quick start in GitHub Codespaces

These commands assume the repository is named `swift`, so it lives in `/workspaces/swift`. If yours has a different name, replace `swift` in the paths with it.

**A. New Codespace** (first time, or after deleting the old one)

The Swift toolchain is not stored in git, so install it once per Codespace:

```bash
cd /workspaces/swift
wget https://download.swift.org/swift-6.0.2-release/ubuntu2404/swift-6.0.2-RELEASE/swift-6.0.2-RELEASE-ubuntu24.04.tar.gz
tar xzf swift-6.0.2-RELEASE-ubuntu24.04.tar.gz
rm swift-6.0.2-RELEASE-ubuntu24.04.tar.gz
echo 'export PATH=/workspaces/swift/swift-6.0.2-RELEASE-ubuntu24.04/usr/bin:$PATH' >> ~/.bashrc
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

cd /workspaces/swift/SwiftPOS
ADMIN_PASSWORD='choose-a-strong-password' DEMO_PASSWORD='choose-a-demo-password' swift run
```

The first build takes a few minutes. Open port **8080** from the **Ports** tab (click *Add Port* and type `8080` if it is not listed), then sign in as `admin`.

**B. Returning to an existing Codespace** (you closed the tab or it timed out)

Your files, the Swift toolchain and the database container should still be there. Start MySQL again and run the app:

```bash
docker start mysql-demo
docker exec mysql-demo mysqladmin ping -u root -psecret   # repeat until "mysqld is alive"

cd /workspaces/swift/SwiftPOS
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

To also create a `demo` account (full features, but no account changes), set `DEMO_PASSWORD` before starting. When it is set, the sign-in page shows the demo login.

A sample `cashier` account is also created. Reset its password under **Staff**, or remove it, before exposing the app publicly. Never reuse a real password for a demo.

Tables and demo data (products, categories, users) are created automatically on first boot. The app uses its own tables (`pos_users`, `products`, `orders`, ...) and does not touch the old MySQLDemo tables.

### Troubleshooting

| Problem | Fix |
|---|---|
| `swift: command not found` | Run `source ~/.bashrc`. If it is still missing, install the toolchain (Codespaces part A above). |
| App crashes at startup with `Connection refused` | MySQL is not running. Run `docker start mysql-demo` and wait for `mysqld is alive`. |
| `Address already in use` | Another copy is still running. Press `Ctrl + C` in its terminal, or run `pkill -f SwiftPOS`. |
| `Could not find Package.swift` | You are in the wrong folder. Run `cd /workspaces/swift/SwiftPOS`, or find it with `find . -name Package.swift -not -path "*/.build/*"`. |
| Login fails against the local database after testing a hosted one | Clear the leftover settings: `unset DB_PASSWORD DB_HOST DB_PORT DB_USER DB_NAME DB_TLS`. |
| Build acting up | `swift package clean && rm -rf .build && swift build` |

---

## User manual

### 1. Signing in

![Login](docs/screenshots/01-login.jpg)

1. Open the app in your browser (port 8080).
2. Enter your **username** and **password**, then click **Sign in**. On the live demo, the demo login is shown below the form.
3. Cashiers land on the register; admins and the demo account land on the dashboard.
4. Wrong credentials show an error message above the form.
5. To end your session, click **Log out** at the bottom of the left sidebar.

### 2. Navigating the app

The left sidebar is your main navigation:

| Menu item | Who sees it | What it is for |
|---|---|---|
| Dashboard | Admin | Shop performance at a glance |
| Point of Sale | Everyone | Ringing up sales |
| Orders | Everyone (cashiers see their own) | Past orders and receipts |
| Products | Admin | Catalogue and inventory |
| Reports | Admin | Sales analysis and CSV export |
| Staff | Admin | User accounts |

Your name and role are shown at the bottom of the sidebar, above **Log out**.

### 3. Dashboard (admin)

![Dashboard](docs/screenshots/02-dashboard.jpg)

The dashboard summarises how the shop is doing today and over the last 7 days:

- **Summary cards:** today's sales, last 7 days, estimated profit (after VAT and product cost) and the number of low-stock items
- **Sales, last 7 days:** a bar chart of daily sales
- **Best sellers:** top products by units sold
- **Needs restocking:** products at or below their low-stock threshold. Click **Manage** to go to Products
- **Recent orders:** the latest orders; click an order number to open its receipt. **All orders** opens the full list
- **Open register** (top right) jumps straight to the Point of Sale

### 4. Point of Sale (register)

![Register](docs/screenshots/03-register.jpg)

**Adding items**
1. Click a product tile to add it to **Current sale**. Tiles show the price and remaining stock.
2. Use the category chips (All items, Coffee, Meals, ...) to filter the grid.
3. Type in the search box, or scan a barcode and press **Enter**, to add by name or SKU. Press `/` to jump to the search box.
4. Use **-** and **+** in the cart to change quantities. You cannot add more than the available stock. Items with no stock are greyed out and marked **Out of stock**.
5. **Clear** empties the cart.

**Discounts**
1. Choose **Discount %** or a fixed amount from the dropdown and enter a value.
2. Cashiers are limited to 10%. Admins can go up to 100%. The server rejects anything above your limit.

**Taking payment**
1. Pick **Cash**, **Card** or **GCash**.
2. For cash, enter the amount received or use the quick buttons (**Exact** plus bill amounts at or above the total, for example ₱100/₱200/₱500/₱1000 for a ₱72 sale, or ₱500/₱1000 for a ₱312 sale). The change due is shown below.
3. Click **Charge**. The sale is saved, stock is reduced, and the receipt opens.

The totals shown are for convenience only. Prices, discounts and VAT are recalculated on the server when you click Charge.

### 5. Orders and receipts

![Orders](docs/screenshots/10-orders.jpg)

1. Open **Orders** to see past sales. It opens on today's date range.
2. Filter by **From** and **To** date and by **Status** (All, Completed, Voided), then click **Apply**.
3. Each row shows the order number, time, cashier, item count, payment method, total and status. Click an order number to open its receipt.

![Receipt](docs/screenshots/04-receipt.jpg)

4. The receipt shows items, subtotal, discount, total, amount tendered, change and the VAT included.
5. **Print receipt** prints just the receipt. **Back** returns to the order list.

**Voiding an order (admin)**

![Voided receipt](docs/screenshots/12-voided-receipt.jpg)

6. Click **Void order** on a receipt. The order is cancelled and its items go back into stock automatically.
7. The receipt is stamped **VOIDED** with the date and time, a confirmation message appears at the top, and the Void button is removed so it cannot be voided twice.
8. Voided orders are excluded from the dashboard and reports.

### 6. Products (admin)

![Products](docs/screenshots/05-products.jpg)

- **Search** by product name or SKU. **Clear** resets the list.
- **New product** opens the form described below.
- The **Margin** column is calculated from price and cost.
- The **Stock** badge turns amber when stock is at or below the low-stock threshold, and red when it reaches zero.
- **Restock:** type a quantity in the box (for example `10`) and click **Apply** to add that many units.
- **Edit** changes a product's details. **Archive** hides a product from the register without deleting its sales history, and it can be restored later.

**Adding a product**

![New product](docs/screenshots/11-new-product.jpg)

Click **New product** and fill in:

| Field | Notes |
|---|---|
| SKU / barcode | What a scanner types at the register |
| Product name | Shown on the product tile and receipt |
| Category | Defaults to *Uncategorized* |
| Selling price (₱) | Entered in pesos and includes VAT |
| Cost (₱) | Used for margin and estimated profit |
| Stock on hand | Starting quantity |
| Low-stock alert at | Defaults to 5; the stock badge turns amber at or below this number |

Click **Create product** to save, or **Cancel** to go back.

**Categories**

![Categories](docs/screenshots/06-categories.jpg)

At the bottom of the Products page, type a name and click **Add category** to create a new one. The number beside each category is how many products use it. Click **x** to remove a category.

### 7. Reports (admin)

![Reports](docs/screenshots/07-reports.jpg)

1. Choose a **From** and **To** date and click **Apply**.
2. The summary cards show gross sales, average order value, discounts given, VAT collected and estimated profit (sales minus VAT minus product cost). Voided orders are excluded.
3. **Daily sales** charts each day in the range.
4. **Export CSV** (top right) downloads the report data for use in Excel or Google Sheets.

![Payment methods and top products](docs/screenshots/08-reports-breakdown.jpg)

Scroll down for the **Payment methods** split (orders and totals per method) and the **Top products** table (units sold and revenue).

### 8. Staff (admin)

![Staff](docs/screenshots/09-staff.jpg)

- The table lists every account with its name, username, role and creation date.
- **Add a staff member:** enter a full name, username, password and role (Cashier or Admin), then click **Add staff member**.
- **Reset password:** type a new password in the row and click **Set**.
- **Remove** deletes an account. You cannot remove your own account (marked **You**).
- Roles: **Cashiers** can ring up sales (discounts up to 10%) and see their own orders. **Admins** can do everything. The **Demo** role can use every feature except account changes.

**Demo mode:** signed in as the demo account, the Staff page is view-only. The server rejects adding staff, resetting passwords and removing people, so the controls are hidden.

![Staff page in demo mode](docs/screenshots/13-staff-demo.jpg)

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
| `ADMIN_PASSWORD` | your private admin password (first boot only) |
| `CASHIER_PASSWORD` | a private password for the sample cashier |
| `DEMO_PASSWORD` | the public demo password |
| `PORT` | `8080` |
| `BUSINESS_NAME` | shop name shown in the app |

5. On first boot the app creates its tables and demo data automatically. Render redeploys on every push to `main`.

To try the image locally against your own database:

```bash
docker build -t swiftpos .
docker run --rm --network host -e DB_PASSWORD=secret swiftpos
```

**Resetting the demo data.** Because the demo is public, visitors can change products, void orders and so on. To restore a clean demo, run this in the database's SQL editor (database `test`), then redeploy the service:

```sql
DROP TABLE IF EXISTS order_items;
DROP TABLE IF EXISTS orders;
DROP TABLE IF EXISTS products;
DROP TABLE IF EXISTS categories;
DROP TABLE IF EXISTS pos_users;
```

On the next start the app rebuilds the tables, the sample catalogue and the admin, cashier and demo accounts from the environment variables. The tables are dropped child-first because orders reference products and users.

**Notes from deploying to a MySQL-compatible database:** TiDB's SQL parser rejects expression defaults like `DEFAULT (UTC_TIMESTAMP())`, so the schema uses `DEFAULT CURRENT_TIMESTAMP`, which both MySQL and TiDB accept. TLS is opt-in through `DB_TLS=true` so local MySQL keeps working unchanged.

---

## Engineering highlights

- **Parameterised SQL everywhere.** The first version of this project built queries with string interpolation, which is vulnerable to SQL injection. That was rewritten.
- **bcrypt password hashing.** The first version stored plain-text passwords.
- **Money as integer centavos**, never floats, so totals never drift.
- **Transactional checkout and void** using MySQL transactions with `SELECT ... FOR UPDATE` row locks, so two cashiers cannot oversell the last item.
- **Server-side pricing.** The browser sends only product ids and quantities; prices, discounts and VAT are computed on the server.
- **Role-based access control** (cashier vs admin) enforced in middleware, including API routes.
- **Line-item snapshots** (name, SKU, unit price, unit cost) so history stays correct after prices change.
- **XSS-safe output.** Leaf auto-escapes, and the register builds its DOM with `textContent`.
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
| `TZ_OFFSET` | `+08:00` | Shop timezone, used for "today" and reports |
| `ADMIN_PASSWORD` | built-in default | Password for the seeded admin (first boot only). Always set your own |
| `CASHIER_PASSWORD` | built-in default | Password for the sample cashier (first boot only) |
| `DEMO_PASSWORD` | not set | Creates a `demo` account (all features, no account changes) and shows its login on the sign-in page |

Example: `BUSINESS_NAME="Kape Kita" TAX_RATE=12 swift run`

## Project layout

```
Package.swift
Sources/SwiftPOS/
  main.swift        entry point
  configure.swift   Leaf, sessions, MySQL pool, migrations
  Store.swift       every query + transactional checkout/void
  Models.swift      view/API models
  Web.swift         session user, middleware, page helpers, form parsing
  routes.swift      all routes, grouped by area
  Support.swift     money, dates, CSV, helpers
Resources/Views/    Leaf templates
Public/css, js/     stylesheet and register script (static files)
docs/screenshots/   images used in this README
```

## Known limitations

- Sessions are stored in memory, so everyone is logged out when the server restarts or the free host wakes from sleep
- The live demo is shared: every visitor sees and changes the same data, and it is reset by hand
- The free hosting tier sleeps when idle, so the first request after a quiet period is slow
- No CSRF tokens or login rate limiting yet
- No automated tests yet
- Single branch and single till; no shift management
- Receipts are for demonstration only and are not BIR-registered official receipts

## Roadmap

- [ ] `XCTVapor` tests for pricing, discount limits and the oversell race
- [ ] CSRF tokens, login rate limiting, secure cookies
- [ ] Session idle timeout
- [x] Demo role (all features except account and password changes)
- [ ] Nightly automatic reset of the demo data
- [ ] Per-visitor isolated demo data
- [ ] Database-backed or Redis session store
- [ ] Refunds / partial returns and a stock-movement history table
- [ ] Customer records and loyalty points
- [ ] Split payments, tips, and shift open/close cash count
- [x] Deploy a live demo (Render + TiDB Cloud)
- [ ] docker-compose for one-command local setup (app + MySQL)
- [ ] GitHub Actions CI (build + tests)
