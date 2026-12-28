// The page of a training run: tabs, search, filters, the proof of each piece of work, and the chart's readout. Without
// this file everything is shown at once. The page replaces its parts while a run goes on (app.js), so what the reader
// chose is kept here and applied again.
(function () {
  "use strict";
  var ledger = document.querySelector("[data-ledger]");
  if (!ledger) return;
  var all = function (sel, from) { return Array.prototype.slice.call((from || document).querySelectorAll(sel)); };
  var chosen = { tab: "tab-feed", filter: "All", text: "", open: {} };
  var tabs = all("[role=tab]", ledger), search = ledger.querySelector("[data-ledger-search]"), none = ledger.querySelector("[data-ledger-none]");

  function apply() {
    tabs.forEach(function (tab) {
      var on = tab.id === chosen.tab, panel = document.getElementById(tab.getAttribute("aria-controls"));
      tab.setAttribute("aria-selected", on);
      tab.tabIndex = on ? 0 : -1;
      panel.toggleAttribute("data-open", on);
      panel.setAttribute("role", "tabpanel");
      panel.setAttribute("aria-labelledby", tab.id);
      var count = panel.querySelector("[data-count]");
      if (!tab.dataset.name) tab.dataset.name = tab.textContent;
      tab.textContent = tab.dataset.name + (count ? " (" + count.dataset.count + ")" : "");
    });
    all("[data-ledger-filter]", ledger).forEach(function (pill) { pill.setAttribute("aria-pressed", pill.dataset.ledgerFilter === chosen.filter); });
    var rows = all("[data-row]", ledger), shown = 0;
    rows.forEach(function (row) {
      var fits = (chosen.filter === "All" || row.dataset.kinds.split(",").indexOf(chosen.filter) >= 0) && row.textContent.toLowerCase().indexOf(chosen.text) >= 0;
      var open = fits && !!chosen.open[row.dataset.row];
      row.hidden = !fits;
      row.querySelector("[data-row-open]").setAttribute("aria-expanded", open);
      document.getElementById("proof-" + row.dataset.row).toggleAttribute("data-open", open);
      if (fits) shown += 1;
    });
    none.hidden = rows.length === 0 || shown > 0;
  }

  ledger.dataset.ready = "";
  ledger.querySelector("[data-ledger-tabs]").hidden = false;
  ledger.querySelector("[data-ledger-filters]").hidden = false;
  tabs.forEach(function (tab, at) {
    tab.addEventListener("click", function () { chosen.tab = tab.id; apply(); });
    tab.addEventListener("keydown", function (event) {
      var step = { ArrowRight: 1, ArrowLeft: -1 }[event.key];
      if (!step) return;
      var next = tabs[(at + step + tabs.length) % tabs.length];
      chosen.tab = next.id;
      apply();
      next.focus();
    });
  });
  search.addEventListener("input", function () { chosen.text = search.value.trim().toLowerCase(); apply(); });
  ledger.addEventListener("click", function (event) {
    var pill = event.target.closest("[data-ledger-filter]"), flag = event.target.closest("[data-flag]"), row = event.target.closest("[data-row]");
    if (pill) { chosen.filter = pill.dataset.ledgerFilter; apply(); return; }
    if (flag) {
      var form = document.querySelector("[data-concern]");
      if (!form) return;
      event.preventDefault();
      form.elements.contribution.value = flag.dataset.flag;
      form.scrollIntoView({ block: "center" });
      form.elements.reason.focus({ preventScroll: true });
      return;
    }
    if (!row || event.target.closest("a") || String(getSelection())) return;
    chosen.open[row.dataset.row] = !chosen.open[row.dataset.row];
    apply();
  });

  // What a point of the chart stands for. The table under the chart says the same.
  document.addEventListener("pointerover", function (event) {
    var point = event.target.closest && event.target.closest("[data-point]"), text = document.querySelector("[data-point-text]");
    if (!text) return;
    text.hidden = !point;
    if (point) text.textContent = point.dataset.point;
  });

  document.addEventListener("potluck:updated", apply);
  apply();
})();
