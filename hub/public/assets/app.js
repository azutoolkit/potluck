// Azu app progressive enhancement. Every page works without this file; it adds the colour
// theme toggle and copy buttons for command snippets. Loaded with `defer` from the same
// origin, so it runs under a strict Content-Security-Policy (script-src 'self').
(function () {
  "use strict";

  function $(sel, root) { return (root || document).querySelector(sel); }
  function $all(sel, root) { return Array.prototype.slice.call((root || document).querySelectorAll(sel)); }
  function store(op, key, value) {
    try { return op === "get" ? localStorage.getItem(key) : op === "set" ? localStorage.setItem(key, value) : localStorage.removeItem(key); } catch (e) { return null; }
  }

  /* ---- Theme toggle: system -> light -> dark (same storage key as the Azu example app) ---- */
  var toggles = $all("[data-theme-toggle]");
  var root = document.documentElement;
  var order = ["system", "light", "dark"];
  var current = function () { return root.getAttribute("data-theme") || "system"; };
  var paint = function () {
    var mode = current();
    toggles.forEach(function (toggle) {
      toggle.hidden = false;
      $("use", toggle).setAttribute("href", "/assets/icons.svg#" + { system: "auto", light: "sun", dark: "moon" }[mode]);
      var text = "Theme: " + (mode === "system" ? "auto" : mode);
      toggle.title = text;
      toggle.setAttribute("aria-label", text + ". Activate to change.");
    });
  };
  toggles.forEach(function (toggle) {
    toggle.addEventListener("click", function () {
      var next = order[(order.indexOf(current()) + 1) % order.length];
      if (next === "system") { root.removeAttribute("data-theme"); store("remove", "azu-theme"); }
      else { root.setAttribute("data-theme", next); store("set", "azu-theme", next); }
      paint();
    });
  });
  paint();

  /* ---- One shared navigation partial; match whole path segments for detail pages. ---- */
  var path = location.pathname.replace(/\/$/, "") || "/";
  var here = $all("[data-nav-link]").map(function (link) {
    return link.getAttribute("href");
  }).filter(function (target) {
    return path === target || (target !== "/" && path.indexOf(target + "/") === 0);
  }).sort(function (a, b) { return b.length - a.length; })[0]; // of /account and /account/agents, the longer
  $all("[data-nav-link]").forEach(function (link) {
    var active = link.getAttribute("href") === here;
    if (active) link.setAttribute("aria-current", "page");
    else link.removeAttribute("aria-current");
  });

  /* ---- Native dialog gives destructive actions keyboard/focus handling. ---- */
  var dialog = $("#delete-confirmation");
  var pendingDelete;
  if (dialog && typeof dialog.showModal === "function") {
    $all("[data-confirm-delete]").forEach(function (form) {
      form.addEventListener("submit", function (event) {
        if (form.dataset.confirmed === "true") return;
        event.preventDefault();
        pendingDelete = form;
        dialog.showModal();
      });
    });
    $("[data-confirm-submit]", dialog).addEventListener("click", function () {
      if (!pendingDelete) return;
      var form = pendingDelete;
      dialog.close();
      form.dataset.confirmed = "true";
      form.requestSubmit();
    });
    dialog.addEventListener("close", function () { pendingDelete = null; });
  }

  /* ---- Copy buttons: <button data-copy-from="#id" hidden> next to a command ---- */
  var status = $("[data-copy-status]");
  function announce(message) {
    if (!status) return;
    status.textContent = "";
    setTimeout(function () { status.textContent = message; }, 30);
  }
  function fallbackCopy(text) {
    var area = document.createElement("textarea");
    area.value = text;
    area.setAttribute("readonly", "");
    area.className = "sr-only";
    document.body.appendChild(area);
    area.select();
    var ok = false;
    try { ok = document.execCommand("copy"); } catch (e) { ok = false; }
    document.body.removeChild(area);
    return ok;
  }
  $all("[data-copy-from]").forEach(function (button) {
    button.hidden = false;
    var label = $("[data-copy-label]", button);
    var idle = label ? label.textContent : "";
    var reset;
    button.addEventListener("click", function () {
      var text = $(button.getAttribute("data-copy-from")).textContent.trim();
      var done = function (ok) {
        if (label) label.textContent = ok ? "Copied" : "Press Ctrl+C";
        announce(ok ? "Copied" : "Copy failed. Select the command and press Ctrl+C.");
        clearTimeout(reset);
        reset = setTimeout(function () { if (label) label.textContent = idle; }, 2000);
      };
      if (navigator.clipboard && navigator.clipboard.writeText) {
        navigator.clipboard.writeText(text).then(function () { done(true); }, function () { done(fallbackCopy(text)); });
      } else {
        done(fallbackCopy(text));
      }
    });
  });
})();

// Potluck: pages that keep themselves up to date, times in the reader's own zone, and commands made for this hub.
(function () {
  "use strict";
  var all = function (sel, from) { return Array.prototype.slice.call((from || document).querySelectorAll(sel)); };
  var verify = document.querySelector("[data-verify]");
  if (verify) verify.textContent = verify.textContent.replace("verify /", "verify " + location.origin + "/");

  function times(from) {
    all("time[data-time]", from).forEach(function (time) {
      var at = new Date(time.dateTime), today = at.toDateString() === new Date().toDateString();
      if (!isNaN(at)) time.textContent = at.toLocaleString([], today ? { hour: "2-digit", minute: "2-digit" } : { month: "short", day: "numeric", hour: "2-digit", minute: "2-digit" });
    });
    all("time[data-day]", from).forEach(function (time) {
      var at = new Date(time.dateTime), now = new Date();
      if (isNaN(at)) return;
      var days = Math.round((new Date(now.getFullYear(), now.getMonth(), now.getDate()) - new Date(at.getFullYear(), at.getMonth(), at.getDate())) / 86400000);
      time.textContent = days <= 0 ? "Today" : days === 1 ? "Yesterday" : at.toLocaleDateString([], { month: "short", day: "numeric" });
    });
  }
  times();

  // The limits a person chooses become the command that starts the worker with them.
  var limits = document.querySelector("[data-limits]");
  if (limits) {
    var start = document.querySelector("[data-start]"), command = start.textContent;
    var threads = limits.querySelector("[data-threads]"), share = limits.querySelector("[data-share]"), battery = limits.querySelector("[data-battery]");
    var show = function () {
      limits.querySelector("[data-threads-text]").textContent = threads.value === "0" ? "as it likes" : threads.value;
      limits.querySelector("[data-share-text]").textContent = share.value + "%";
      start.textContent = command + (threads.value === "0" ? "" : " --threads " + threads.value) + (share.value === "80" ? "" : " --gpu-share " + share.value / 100) + (battery.checked ? " --on-battery" : "");
    };
    limits.hidden = false;
    limits.addEventListener("input", show);
    show();
  }

  // [data-live] names the address a page is read from again. Each [data-part] in the answer replaces the one here.
  var live = document.querySelector("[data-live]");
  if (!live) return;
  var busy = false, seen = {};
  setInterval(function () {
    if (busy || document.hidden || String(getSelection())) return;
    busy = true;
    fetch(live.dataset.live, { headers: { Accept: "text/html" } }).then(function (answer) {
      return answer.ok && !answer.redirected ? answer.text() : null;
    }).then(function (html) {
      if (html === null) return;
      var fresh = new DOMParser().parseFromString(html, "text/html");
      all("[data-part]", live).forEach(function (part) {
        var next = fresh.querySelector('[data-part="' + part.dataset.part + '"]');
        // Not under the hands of someone who uses it.
        if (!next || seen[part.dataset.part] === next.innerHTML || part.contains(document.activeElement)) return;
        var open = all("details[open][data-keep]", part).map(function (one) { return one.dataset.keep; });
        seen[part.dataset.part] = next.innerHTML;
        part.innerHTML = next.innerHTML;
        open.forEach(function (name) { part.querySelector('[data-keep="' + name + '"]').open = true; });
        times(part);
      });
      document.dispatchEvent(new CustomEvent("potluck:updated"));
    }).catch(function () { /* offline: the next try may work */ }).finally(function () { busy = false; });
  }, 4000);
})();
