/* SwiftPOS register — talks to /api/products and /api/checkout.
   The browser only sends product ids + quantities; the server prices everything. */
(function () {
    'use strict';

    var root = document.getElementById('pos');
    if (!root) return;

    var TAX = parseInt(root.dataset.tax, 10) || 0;
    var MAX_DISC = parseInt(root.dataset.maxDiscount, 10) || 0;

    var $ = function (id) { return document.getElementById(id); };
    var els = {
        search: $('search'), chips: $('chips'), grid: $('grid'), lines: $('lines'),
        clear: $('clear'), discType: $('disc-type'), discValue: $('disc-value'), discWarn: $('disc-warn'),
        sub: $('t-sub'), disc: $('t-disc'), rowDisc: $('row-disc'), tax: $('t-tax'), total: $('t-total'),
        cashBox: $('cash-box'), tendered: $('tendered'), quick: $('quick'), change: $('t-change'),
        charge: $('charge'), done: $('done'), doneNo: $('done-no'), doneTotal: $('done-total'),
        doneChange: $('done-change'), doneReceipt: $('done-receipt'), doneNew: $('done-new'), toast: $('toast'),
        cartBar: $('cart-bar'), cartCount: $('cart-count'), cartBarTotal: $('cart-bar-total'), cartClose: $('cart-close'),
        confirm: $('confirm'), confirmCount: $('confirm-count'), confirmLines: $('confirm-lines'),
        cDiscRow: $('c-disc-row'), cDisc: $('c-disc'), cTotal: $('c-total'), cMethod: $('c-method'),
        cCashRow: $('c-cash-row'), cCash: $('c-cash'), cChangeRow: $('c-change-row'), cChange: $('c-change'),
        confirmBack: $('confirm-back'), confirmOk: $('confirm-ok'),
        clearConfirm: $('clear-confirm'), clearBack: $('clear-back'), clearOk: $('clear-ok')
    };

    var state = {
        products: [],
        cart: new Map(),     // productId -> qty
        category: 'all',
        query: '',
        method: 'cash',
        busy: false
    };

    /* ---------- helpers ---------- */

    function peso(cents) {
        var neg = cents < 0;
        var v = Math.abs(Math.round(cents));
        var whole = Math.floor(v / 100).toString().replace(/\B(?=(\d{3})+(?!\d))/g, ',');
        var frac = (v % 100).toString().padStart(2, '0');
        return (neg ? '-' : '') + '₱' + whole + '.' + frac;
    }

    function h(tag, props) {
        var el = document.createElement(tag);
        props = props || {};
        Object.keys(props).forEach(function (k) {
            var v = props[k];
            if (v === false || v == null) return;
            if (k === 'class') el.className = v;
            else if (k === 'text') el.textContent = v;
            else if (k.indexOf('on') === 0) el.addEventListener(k.slice(2), v);
            else el.setAttribute(k, v === true ? '' : v);
        });
        for (var i = 2; i < arguments.length; i++) {
            var kids = [].concat(arguments[i]);
            kids.forEach(function (kid) { if (kid != null) el.append(kid); });
        }
        return el;
    }

    var toastTimer;
    function toast(message, bad) {
        els.toast.textContent = message;
        els.toast.className = 'toast' + (bad ? ' bad' : '');
        els.toast.hidden = false;
        clearTimeout(toastTimer);
        toastTimer = setTimeout(function () { els.toast.hidden = true; }, 3200);
    }

    function productById(id) {
        for (var i = 0; i < state.products.length; i++) {
            if (state.products[i].id === id) return state.products[i];
        }
        return null;
    }

    /* ---------- catalogue ---------- */

    function visibleProducts() {
        var q = state.query.trim().toLowerCase();
        return state.products.filter(function (p) {
            if (state.category !== 'all' && p.category !== state.category) return false;
            if (!q) return true;
            return p.name.toLowerCase().indexOf(q) !== -1 || p.sku.toLowerCase().indexOf(q) !== -1;
        });
    }

    function renderChips() {
        var cats = [];
        state.products.forEach(function (p) { if (cats.indexOf(p.category) === -1) cats.push(p.category); });
        cats.sort();
        els.chips.replaceChildren();
        ['all'].concat(cats).forEach(function (c) {
            els.chips.append(h('button', {
                type: 'button',
                class: 'chip' + (state.category === c ? ' active' : ''),
                text: c === 'all' ? 'All items' : c,
                onclick: function () { state.category = c; renderChips(); renderGrid(); }
            }));
        });
    }

    function renderGrid() {
        var list = visibleProducts();
        els.grid.replaceChildren();
        if (!list.length) {
            els.grid.append(h('p', { class: 'cart-empty', text: 'No products match your search.' }));
            return;
        }
        list.forEach(function (p) {
            var inCart = state.cart.get(p.id) || 0;
            var left = p.stock - inCart;
            var stockLabel = p.stock <= 0 ? 'Out of stock' : (left + ' left');
            els.grid.append(h('button', {
                type: 'button',
                class: 'tile' + (inCart ? ' in-cart' : ''),
                disabled: p.stock <= 0 || left <= 0,
                onclick: function () { addToCart(p.id); }
            },
                h('span', { class: 'tile-name', text: p.name }),
                h('span', { class: 'tile-meta' },
                    h('span', { class: 'tile-price', text: peso(p.price) }),
                    h('span', { class: 'badge ' + (p.stock <= 0 ? 'out' : (p.stock <= p.lowStockAt ? 'low' : 'ok')) + ' tile-stock', text: stockLabel })
                )
            ));
        });
    }

    /* ---------- cart ---------- */

    function addToCart(id) {
        var p = productById(id);
        if (!p) return;
        var qty = state.cart.get(id) || 0;
        if (qty + 1 > p.stock) { toast('Only ' + p.stock + ' of ' + p.name + ' in stock', true); return; }
        state.cart.set(id, qty + 1);
        refresh();
    }

    function setQty(id, qty) {
        var p = productById(id);
        if (!p) return;
        if (qty <= 0) { state.cart.delete(id); }
        else if (qty > p.stock) { toast('Only ' + p.stock + ' of ' + p.name + ' in stock', true); return; }
        else { state.cart.set(id, qty); }
        refresh();
    }

    function renderLines() {
        els.lines.replaceChildren();
        if (!state.cart.size) {
            els.lines.append(h('p', { class: 'cart-empty', text: 'Tap a product to start a sale.' }));
            return;
        }
        state.cart.forEach(function (qty, id) {
            var p = productById(id);
            if (!p) return;
            els.lines.append(h('div', { class: 'line' },
                h('span', { class: 'line-name', text: p.name }),
                h('span', { class: 'line-total', text: peso(p.price * qty) }),
                h('span', { class: 'line-unit', text: qty + ' × ' + peso(p.price) }),
                h('span', { class: 'stepper' },
                    h('button', { type: 'button', 'aria-label': 'Remove one', text: '−', onclick: function () { setQty(id, qty - 1); } }),
                    h('span', { class: 'q', text: String(qty) }),
                    h('button', { type: 'button', 'aria-label': 'Add one', text: '+', onclick: function () { setQty(id, qty + 1); } })
                )
            ));
        });
    }

    /* ---------- totals ---------- */

    function calc() {
        var subtotal = 0;
        state.cart.forEach(function (qty, id) {
            var p = productById(id);
            if (p) subtotal += p.price * qty;
        });

        var type = els.discType.value;
        var raw = parseFloat(els.discValue.value);
        var discount = 0;
        var warning = '';
        var discountValue = 0;

        if (type === 'percent' && raw > 0) {
            if (raw > MAX_DISC) { warning = 'Your role can give up to ' + MAX_DISC + '% off.'; }
            else if (raw > 100) { warning = 'Discount can’t exceed 100%.'; }
            else { discountValue = Math.round(raw); discount = Math.round(subtotal * discountValue / 100); }
        } else if (type === 'fixed' && raw > 0) {
            var cents = Math.round(raw * 100);
            if (cents > subtotal) { warning = 'Discount is more than the subtotal.'; }
            else if (MAX_DISC < 100 && cents * 100 > subtotal * MAX_DISC) { warning = 'Your role can give up to ' + MAX_DISC + '% off.'; }
            else { discountValue = cents; discount = cents; }
        }

        var total = subtotal - discount;
        var net = Math.round(total * 100 / (100 + TAX));
        var tax = total - net;
        return { subtotal: subtotal, discount: discount, total: total, tax: tax, warning: warning, type: type, discountValue: discountValue };
    }

    function tenderedCents() {
        var v = parseFloat(els.tendered.value);
        return isFinite(v) && v > 0 ? Math.round(v * 100) : 0;
    }

    /* Phones: the sale panel is a bottom sheet, opened from the bar at the bottom. */
    function setCart(open) {
        root.classList.toggle('cart-open', open);
        els.cartBar.setAttribute('aria-expanded', open ? 'true' : 'false');
    }

    function renderTotals() {
        var c = calc();
        els.sub.textContent = peso(c.subtotal);
        els.rowDisc.hidden = c.discount === 0;
        els.disc.textContent = '-' + peso(c.discount);
        els.tax.textContent = peso(c.tax);
        els.total.textContent = peso(c.total);
        els.discWarn.hidden = !c.warning;
        els.discWarn.textContent = c.warning;

        var cash = state.method === 'cash';
        els.cashBox.hidden = !cash;
        var received = tenderedCents();
        var change = received - c.total;
        els.change.textContent = peso(Math.max(change, 0));
        els.change.parentElement.classList.toggle('short', cash && received > 0 && change < 0);

        els.quick.replaceChildren();
        if (c.total > 0) {
            els.quick.append(h('button', { type: 'button', text: 'Exact', onclick: function () { els.tendered.value = (c.total / 100).toFixed(2); renderTotals(); } }));
            [100, 200, 500, 1000].forEach(function (bill) {
                if (bill * 100 >= c.total) {
                    els.quick.append(h('button', { type: 'button', text: '₱' + bill, onclick: function () { els.tendered.value = bill.toFixed(2); renderTotals(); } }));
                }
            });
        }

        var ok = c.total > 0 && !c.warning && !state.busy && (!cash || received >= c.total);
        els.charge.disabled = !ok;
        els.charge.textContent = state.busy ? 'Processing…' : 'Charge ' + peso(c.total);

        var count = 0;
        state.cart.forEach(function (qty) { count += qty; });
        els.cartBar.hidden = count === 0;
        els.cartCount.textContent = count + (count === 1 ? ' item' : ' items');
        els.cartBarTotal.textContent = peso(c.total);
        if (count === 0) setCart(false);
    }

    function refresh() {
        renderLines();
        renderGrid();
        renderTotals();
    }

    function resetSale() {
        state.cart.clear();
        els.discType.value = 'none';
        els.discValue.value = '';
        els.discValue.disabled = true;
        els.tendered.value = '';
        refresh();
    }

    /* ---------- checkout ---------- */

    function loadProducts() {
        return fetch('/api/products', { headers: { 'Accept': 'application/json' }, credentials: 'same-origin' })
            .then(function (r) {
                if (r.status === 401) { window.location.href = '/login'; throw new Error('Session expired'); }
                if (!r.ok) throw new Error('Could not load products');
                return r.json();
            })
            .then(function (list) {
                state.products = list;
                // Drop cart lines for products that vanished or ran out.
                state.cart.forEach(function (qty, id) {
                    var p = productById(id);
                    if (!p || p.stock <= 0) state.cart.delete(id);
                    else if (qty > p.stock) state.cart.set(id, p.stock);
                });
                renderChips();
                refresh();
            });
    }

    /* Review the sale before it is saved: nothing is sent until "Confirm sale" is pressed. */
    function openConfirm() {
        if (els.charge.disabled) return;
        var c = calc();
        var count = 0;
        els.confirmLines.replaceChildren();
        state.cart.forEach(function (qty, id) {
            var p = productById(id);
            if (!p) return;
            count += qty;
            els.confirmLines.append(h('li', {},
                h('span', { text: qty + ' × ' + p.name }),
                h('span', { text: peso(p.price * qty) })));
        });
        els.confirmCount.textContent = count + (count === 1 ? ' item' : ' items');
        els.cDiscRow.hidden = c.discount === 0;
        els.cDisc.textContent = '-' + peso(c.discount);
        els.cTotal.textContent = peso(c.total);
        els.cMethod.textContent = state.method === 'cash' ? 'Cash' : (state.method === 'card' ? 'Card' : 'GCash');
        var cash = state.method === 'cash';
        els.cCashRow.hidden = !cash;
        els.cChangeRow.hidden = !cash;
        if (cash) {
            var received = tenderedCents();
            els.cCash.textContent = peso(received);
            els.cChange.textContent = peso(Math.max(received - c.total, 0));
        }
        if (typeof els.confirm.showModal === 'function') els.confirm.showModal();
        else if (window.confirm('Charge ' + peso(c.total) + '?')) checkout();
    }

    function checkout() {
        var c = calc();
        if (els.charge.disabled) return;
        state.busy = true;
        renderTotals();

        var body = {
            items: Array.from(state.cart.entries()).map(function (e) { return { productId: e[0], qty: e[1] }; }),
            discountType: c.discount > 0 ? c.type : 'none',
            discountValue: c.discount > 0 ? c.discountValue : 0,
            paymentMethod: state.method,
            tendered: state.method === 'cash' ? tenderedCents() : c.total
        };

        fetch('/api/checkout', {
            method: 'POST',
            credentials: 'same-origin',
            headers: {
                'Content-Type': 'application/json',
                'Accept': 'application/json',
                'X-CSRF-Token': (document.querySelector('meta[name="csrf-token"]') || {}).content || ''
            },
            body: JSON.stringify(body)
        })
            .then(function (r) {
                return r.json().catch(function () { return {}; }).then(function (data) {
                    if (r.status === 401) { window.location.href = '/login'; throw new Error('Session expired'); }
                    if (!r.ok) throw new Error(data.reason || 'Checkout failed');
                    return data;
                });
            })
            .then(function (res) {
                els.doneNo.textContent = res.orderNo;
                els.doneTotal.textContent = res.totalText;
                els.doneChange.hidden = !res.isCash;
                els.doneChange.textContent = 'Change: ' + res.changeText;
                els.doneReceipt.href = '/orders/' + res.orderId;
                if (typeof els.done.showModal === 'function') els.done.showModal();
                else toast('Sale complete: ' + res.orderNo);
                state.busy = false;
                resetSale();
                loadProducts().catch(function () {});
            })
            .catch(function (err) {
                state.busy = false;
                toast(err.message, true);
                renderTotals();
                loadProducts().catch(function () {});
            });
    }

    /* ---------- events ---------- */

    els.search.addEventListener('input', function () { state.query = els.search.value; renderGrid(); });

    // Barcode scanners type the SKU and press Enter: add an exact SKU match, or the only result.
    els.search.addEventListener('keydown', function (e) {
        if (e.key === 'Enter') {
            e.preventDefault();
            var q = els.search.value.trim().toLowerCase();
            if (!q) return;
            var exact = state.products.filter(function (p) { return p.sku.toLowerCase() === q; })[0];
            var list = visibleProducts();
            var pick = exact || (list.length === 1 ? list[0] : null);
            if (pick) { addToCart(pick.id); els.search.value = ''; state.query = ''; renderGrid(); }
            else toast('No single match for “' + els.search.value + '”', true);
        } else if (e.key === 'Escape') {
            els.search.value = ''; state.query = ''; renderGrid();
        }
    });

    document.addEventListener('keydown', function (e) {
        var tag = (document.activeElement && document.activeElement.tagName) || '';
        if (e.key === '/' && tag !== 'INPUT' && tag !== 'SELECT' && tag !== 'TEXTAREA') {
            e.preventDefault();
            els.search.focus();
        }
    });

    els.clear.addEventListener('click', function () {
        if (!state.cart.size) return;
        if (typeof els.clearConfirm.showModal === 'function') els.clearConfirm.showModal();
        else if (window.confirm('Clear the current sale?')) resetSale();
    });
    els.clearBack.addEventListener('click', function () { els.clearConfirm.close(); });
    els.clearOk.addEventListener('click', function () { els.clearConfirm.close(); resetSale(); });
    els.clearConfirm.addEventListener('click', function (e) { if (e.target === els.clearConfirm) els.clearConfirm.close(); });

    els.discType.addEventListener('change', function () {
        els.discValue.disabled = els.discType.value === 'none';
        if (els.discType.value === 'none') els.discValue.value = '';
        else els.discValue.focus();
        renderTotals();
    });
    els.discValue.addEventListener('input', renderTotals);
    els.tendered.addEventListener('input', renderTotals);

    Array.prototype.forEach.call(document.querySelectorAll('.method'), function (btn) {
        btn.addEventListener('click', function () {
            state.method = btn.dataset.method;
            Array.prototype.forEach.call(document.querySelectorAll('.method'), function (b) {
                b.classList.toggle('active', b === btn);
            });
            renderTotals();
        });
    });

    els.charge.addEventListener('click', openConfirm);
    els.confirmBack.addEventListener('click', function () { els.confirm.close(); });
    els.confirmOk.addEventListener('click', function () { els.confirm.close(); checkout(); });
    els.confirm.addEventListener('click', function (e) { if (e.target === els.confirm) els.confirm.close(); });
    els.cartBar.addEventListener('click', function () { setCart(true); });
    els.cartClose.addEventListener('click', function () { setCart(false); });
    root.addEventListener('click', function (e) { if (e.target === root) setCart(false); });
    document.addEventListener('keydown', function (e) { if (e.key === 'Escape' && !els.confirm.open && !els.clearConfirm.open) setCart(false); });
    if (window.matchMedia && window.matchMedia('(max-width: 900px)').matches) { els.search.placeholder = 'Search products or SKU…'; }
    els.doneNew.addEventListener('click', function () { els.done.close(); els.search.focus(); });

    loadProducts().catch(function (err) { toast(err.message, true); });
})();
