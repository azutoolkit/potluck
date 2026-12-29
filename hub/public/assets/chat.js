// The chat page. What a model writes arrives as text and is shown as text; the formatted version comes from the hub,
// which escapes it (src/services/chat/markdown.cr).
(function () {
  "use strict";
  var root = document.querySelector("[data-chat]");
  if (!root) return;
  var $ = function (name, from) { return (from || root).querySelector("[data-" + name + "]"); };
  var chat = Number(root.dataset.id);
  var form = $("ask"), box = form.elements.text, send = $("send"), stop = $("stop");
  var list = $("messages"), scroll = $("scroll"), error = $("error"), said = $("said");
  var writing = null;

  var NOTES = {
    stopped: "You stopped this answer.", failed: "No answer came. Try again in a moment.",
    away: "Our own server is away. Members' computers do not get this chat, so try again later.", cut: "This answer reached the longest length.",
    writing: "This answer was not finished.", pending: "This answer was not finished."
  };

  function post(path, values) {
    var body = new URLSearchParams(values || {});
    body.set("_csrf", root.dataset.csrf);
    return fetch(path, { method: "POST", body: body, headers: { Accept: "application/json", "X-CSRF-TOKEN": root.dataset.csrf } }).then(function (answer) {
      return answer.json().catch(function () { return {}; }).then(function (json) {
        if (answer.ok) return json;
        throw new Error(json.title || json.Title || "That did not work. Try again.");
      });
    });
  }

  function complain(problem) { error.textContent = problem.message || String(problem); error.hidden = false; }
  function made(name) { return document.querySelector('template[data-new="' + name + '"]').content.firstElementChild.cloneNode(true); }
  function toEnd(always) { if (always || scroll.scrollHeight - scroll.scrollTop - scroll.clientHeight < 160) scroll.scrollTop = scroll.scrollHeight; }

  function question(id, text) {
    var item = made("question");
    item.dataset.question = id;
    $("text", item).textContent = text;
    return item;
  }

  function answerBox(id, model) {
    var item = made("answer");
    item.dataset.answer = id;
    $("tools", item).hidden = true;
    $("model", item).textContent = model;
    $("care", item).hidden = $("kept").hidden;
    return item;
  }

  // From here on only the hub's own server answers this chat.
  function keep() {
    $("kept").hidden = false;
    list.querySelectorAll("[data-care]").forEach(function (line) { line.hidden = false; });
  }

  // The new chat's place in the list.
  function listed(id, title) {
    var row = made("chat");
    row.dataset.chatRow = id;
    row.querySelector("a").href = "/chat/" + id;
    row.querySelector("[data-row-title]").textContent = title;
    row.querySelector("[data-day]").textContent = "Today";
    var save = row.querySelector("[data-row-save]");
    save.href = "/chat/" + id + "/text";
    save.setAttribute("aria-label", "Download " + title);
    row.querySelector("[data-row-delete]").setAttribute("aria-label", "Delete " + title);
    document.querySelector("[data-titles]").prepend(row);
    $("title").textContent = title;
    $("chat-tools").hidden = false;
  }

  function read(item, id) {
    var body = $("body", item), note = $("note", item), paragraph = null, over = false;
    note.textContent = "Thinking...";
    send.hidden = true; stop.hidden = false;
    var stream = new EventSource("/chat/" + chat + "/answers/" + id);
    writing = { id: id, stream: stream };
    function finish(state) {
      over = true;
      item.dataset.state = state;
      stream.close(); writing = null;
      send.hidden = false; stop.hidden = true;
      note.textContent = NOTES[state] || "";
      $("tools", item).hidden = false;
      said.textContent = state === "done" ? "The answer is ready." : note.textContent;
      if (location.pathname === "/chat") history.replaceState(null, "", "/chat/" + chat);
    }
    stream.onmessage = function (event) {
      var message = JSON.parse(event.data);
      if (message.kind === "waiting") {
        note.textContent = Number(message.text) > 0 ? message.text + " people are before you." : "You are next.";
      } else if (message.kind === "kept") {
        keep();
        toEnd();
      } else if (message.kind === "text") {
        if (!paragraph) { paragraph = document.createElement("p"); paragraph.className = "whitespace-pre-wrap"; body.replaceChildren(paragraph); }
        note.textContent = "";
        paragraph.textContent += message.text;
        toEnd();
      } else if (message.kind === "help" || message.kind === "blocked") {
        var text = document.createElement("p");
        text.className = "whitespace-pre-wrap";
        text.textContent = message.text;
        body.replaceChildren(text);
        finish(message.kind);
        toEnd();
      } else {
        body.innerHTML = message.text; // made and escaped by the hub
        finish(message.kind);
        toEnd();
      }
    };
    stream.onerror = function () { if (!over) finish("failed"); };
  }

  form.addEventListener("submit", function (event) {
    event.preventDefault();
    var text = box.value.trim();
    if (!text || writing || send.disabled) return;
    error.hidden = true;
    send.disabled = true;
    post("/chat", { text: text, model: form.elements.model.value, chat: chat }).then(function (begun) {
      var fresh = chat === 0;
      chat = begun.chat;
      var empty = $("empty");
      if (empty) empty.remove();
      box.value = "";
      var used = document.querySelector("[data-used]");
      if (used) used.textContent = document.querySelector("[data-used-bar]").value = Number(used.textContent) + 1;
      list.append(question(begun.question, text));
      var item = answerBox(begun.answer, begun.model);
      list.append(item);
      if (fresh) listed(chat, begun.title);
      toEnd(true);
      read(item, begun.answer);
    }).catch(complain).finally(function () { send.disabled = false; });
  });

  box.addEventListener("keydown", function (event) {
    if (event.key === "Enter" && !event.shiftKey && !event.isComposing) { event.preventDefault(); form.requestSubmit(); }
  });
  stop.addEventListener("click", function () { if (writing) post("/chat/" + chat + "/answers/" + writing.id + "/stop").catch(complain); });

  // One dialog for renaming, editing and reporting.
  var dialog = document.querySelector("[data-dialog]");
  function askFor(title, text, value, ok, then) {
    dialog.querySelector("[data-dialog-title]").textContent = title;
    dialog.querySelector("[data-dialog-text]").textContent = text;
    dialog.querySelector("[data-dialog-ok]").textContent = ok;
    var input = dialog.querySelector("[data-dialog-input]");
    input.value = value;
    dialog.returnValue = "";
    dialog.onclose = function () { if (dialog.returnValue === "ok" && input.value.trim()) then(input.value.trim()); };
    dialog.showModal();
    input.focus();
  }

  function again(questionId, text) {
    if (writing) return;
    post("/chat/" + chat + "/again", { message: questionId, text: text || "", model: form.elements.model.value }).then(function () { location.href = "/chat/" + chat; }).catch(complain);
  }

  list.addEventListener("click", function (event) {
    var button = event.target.closest("button");
    if (!button) return;
    var item = button.closest("article");
    if (button.hasAttribute("data-copy-code")) copy(button, button.closest(".code").querySelector("code").textContent);
    else if (button.hasAttribute("data-copy-answer")) copy(button, $("body", item).innerText);
    else if (button.hasAttribute("data-edit")) askFor("Change your message", "What came after it is replaced by a new answer.", $("text", item).textContent, "Send", function (text) { again(item.dataset.question, text); });
    else if (button.hasAttribute("data-again")) {
      again(item.previousElementSibling.dataset.question);
    } else if (button.hasAttribute("data-report")) askFor("Report this answer", "Maintainers will see this answer and your reason. They will not see your question.", "", "Report", function (reason) {
      post("/chat/" + chat + "/answers/" + item.dataset.answer + "/report", { reason: reason }).then(function () { $("note", item).textContent = "Reported. Thank you."; }).catch(complain);
    });
  });

  function copy(button, text) {
    navigator.clipboard.writeText(text).then(function () {
      var place = button.querySelector("[data-label]") || button;
      place.textContent = "Copied";
      setTimeout(function () { place.textContent = "Copy"; }, 1500);
    }, function () { complain(new Error("The browser did not allow copying.")); });
  }

  $("rename").addEventListener("click", function () {
    askFor("Rename this chat", "", $("title").textContent, "Rename", function (title) {
      post("/chat/" + chat + "/title", { title: title.slice(0, 100) }).then(function () { location.href = "/chat/" + chat; }).catch(complain);
    });
  });

  function remove(id) {
    if (!confirm("Delete this chat for good?")) return;
    post("/chat/" + id + "/delete").then(function () {
      if (Number(id) === chat) location.href = "/chat";
      else document.querySelector('[data-chat-row="' + id + '"]').remove();
    }).catch(complain);
  }
  $("delete-chat").addEventListener("click", function () { remove(chat); });
  document.querySelector("[data-titles]").addEventListener("click", function (event) {
    if (event.target.closest("[data-row-delete]")) remove(event.target.closest("[data-chat-row]").dataset.chatRow);
  });

  var wishes = document.querySelector("[data-instructions]");
  wishes.addEventListener("submit", function (event) {
    event.preventDefault();
    var label = wishes.querySelector("[data-label]");
    post("/account/instructions", { instructions: wishes.elements.instructions.value }).then(function () {
      label.textContent = "Saved";
      setTimeout(function () { label.textContent = "Save"; }, 1500);
    }).catch(complain);
  });

  // The public work behind the chosen model.
  var madeBy = $("made-by"), models = form.elements.model;
  function credit() {
    var option = models.selectedOptions[0], slug = option && option.dataset.slug;
    madeBy.hidden = !slug;
    if (!slug) return;
    madeBy.href = "/training/" + slug;
    madeBy.querySelector("[data-label]").textContent = option.dataset.work + " contributions";
  }
  models.addEventListener("change", credit);
  credit();

  // A text file becomes part of the message. It is read here and goes nowhere before the message is sent.
  var file = $("file");
  $("attach").addEventListener("click", function () { file.click(); });
  file.addEventListener("change", function () {
    var one = file.files[0];
    if (!one) return;
    file.value = "";
    error.hidden = true;
    var room = box.maxLength - box.value.length;
    (one.size > 4 * room ? Promise.resolve(null) : one.text()).then(function (text) {
      var added = text === null ? null : (box.value ? "\n\n" : "") + one.name + ":\n" + text.trim();
      if (added === null || added.length > room) return complain(new Error("This file is too long. A message has room for " + box.maxLength + " characters."));
      if (added.indexOf("\u0000") >= 0) return complain(new Error("This does not look like a text file."));
      box.value += added;
      box.focus();
    }).catch(complain);
  });

  // The list of chats can be put away.
  var side = $("side"), toggle = $("side-toggle");
  function put(away) { side.classList.toggle("md:block", !away); toggle.setAttribute("aria-expanded", !away); }
  toggle.addEventListener("click", function () {
    var away = side.classList.contains("md:block");
    put(away);
    try { localStorage.setItem("potluck-chats", away ? "away" : "here"); } catch (e) { /* not kept */ }
  });
  try { put(localStorage.getItem("potluck-chats") === "away"); } catch (e) { /* shown */ }

  document.querySelectorAll("[data-search]").forEach(function (search) {
    search.addEventListener("input", function () {
      var wanted = search.value.toLowerCase();
      document.querySelectorAll("[data-titles] li").forEach(function (line) { line.hidden = line.querySelector("[data-row-title]").textContent.toLowerCase().indexOf(wanted) < 0; });
    });
  });

  // On a phone the list of chats moves into the drawer.
  var drawer = $("drawer-slot"), chats = document.querySelector("[data-chat-list]"), home = chats.parentElement;
  var wide = matchMedia("(min-width: 48rem)");
  function place() { (wide.matches ? home : drawer).append(chats); }
  wide.addEventListener("change", place);
  place();

  // Answers that did not end well say so. A new one (after "Try again") is read now.
  list.querySelectorAll("[data-answer]").forEach(function (item) {
    if (item.dataset.state === "pending") { $("tools", item).hidden = true; read(item, item.dataset.answer); }
    else $("note", item).textContent = NOTES[item.dataset.state] || "";
  });
  toEnd(true);
})();
