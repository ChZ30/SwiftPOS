(function () {
    'use strict';
    var form = document.getElementById('closing-form');
    if (!form) return;
    var cashSales = parseInt(form.dataset.cashSales, 10) || 0;
    var floatEl = form.elements['openingFloat'];
    var countedEl = form.elements['counted'];
    var expectedEl = document.getElementById('expected');
    var diffEl = document.getElementById('difference');
    var money = new Intl.NumberFormat('en-PH', { style: 'currency', currency: 'PHP' });

    function cents(text) {
        var n = parseFloat(String(text).replace(/[,\u20b1\s]/g, ''));
        return isNaN(n) ? null : Math.round(n * 100);
    }
    function peso(c) { return money.format(c / 100); }

    // Live preview while typing. The server recalculates everything when you press Save.
    function update() {
        var start = cents(floatEl.value) || 0;
        var expected = start + cashSales;
        expectedEl.textContent = peso(expected);
        var counted = cents(countedEl.value);
        if (counted === null) {
            diffEl.textContent = 'Not counted yet';
            diffEl.className = '';
            return;
        }
        var diff = counted - expected;
        if (diff === 0) { diffEl.textContent = 'Balanced'; diffEl.className = 'gain'; }
        else if (diff > 0) { diffEl.textContent = 'Over by ' + peso(diff); diffEl.className = 'over'; }
        else { diffEl.textContent = 'Short by ' + peso(-diff); diffEl.className = 'loss'; }
    }

    // Only digits and one decimal point, with at most two decimals (letters are removed as you type or paste).
    function clean(el) {
        var v = el.value.replace(/[^0-9.]/g, '');
        var dot = v.indexOf('.');
        if (dot !== -1) {
            v = v.slice(0, dot + 1) + v.slice(dot + 1).replace(/\./g, '').slice(0, 2);
        }
        if (v !== el.value) el.value = v;
    }
    [floatEl, countedEl].forEach(function (el) {
        el.addEventListener('input', function () { clean(el); update(); });
    });
    update();
})();
