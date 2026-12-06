(function () {
    'use strict';
    var dialog = document.getElementById('ask');
    if (!dialog) return;
    var title = document.getElementById('ask-title');
    var text = document.getElementById('ask-text');
    var ok = document.getElementById('ask-ok');
    var back = document.getElementById('ask-back');
    var pending = null;

    function close() { pending = null; dialog.close(); }

    // Any form with data-confirm-title asks first. Nothing is sent until the person confirms.
    document.addEventListener('submit', function (e) {
        var form = e.target;
        if (!form.dataset || !form.dataset.confirmTitle) return;
        if (typeof dialog.showModal !== 'function') {
            if (!window.confirm(form.dataset.confirmTitle)) e.preventDefault();
            return;
        }
        e.preventDefault();
        pending = form;
        title.textContent = form.dataset.confirmTitle;
        text.textContent = form.dataset.confirmText || '';
        ok.textContent = form.dataset.confirmButton || 'Confirm';
        ok.className = 'btn ' + (form.dataset.confirmTone === 'good' ? 'good' : 'danger');
        dialog.showModal();
        back.focus();
    });

    back.addEventListener('click', close);
    ok.addEventListener('click', function () {
        var form = pending;
        close();
        if (form) form.submit();
    });
    dialog.addEventListener('click', function (e) { if (e.target === dialog) close(); });
    dialog.addEventListener('cancel', function () { pending = null; });

    // Stock box: you can't type a removal bigger than what is on hand (stops at -stock).
    document.addEventListener('input', function (e) {
        var el = e.target;
        if (!el.matches || !el.matches('input[data-stock]')) return;
        var stock = parseInt(el.dataset.stock, 10);
        var value = parseInt(el.value, 10);
        if (!isNaN(value) && value < -stock) el.value = String(-stock);
    });
})();
