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
    stopped: "You stopped this answer.", failed: "No answer came. Try again in a moment.", cut: "This answer reached the longest length.",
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
  function element(html) { var holder = document.createElement("template"); holder.innerHTML = html; return holder.content.firstElementChild; }
  function toEnd(always) { if (always || scroll.scrollHeight - scroll.scrollTop - scroll.clientHeight < 160) scroll.scrollTop = scroll.scrollHeight; }

  function question(text) {
    var item = element('<article class="flex flex-col items-end gap-1"><h2 class="sr-only">You</h2><p class="max-w-[85%] whitespace-pre-wrap break-words rounded-box bg-primary/10 px-4 py-3" data-text></p></article>');
    $("text", item).textContent = text;
    return item;
  }

  function answerBox(id, model) {
    var item = element('<article><h2 class="mb-1 text-sm font-semibold"></h2><div class="prose-chat" data-body></div><p class="mt-1 text-sm text-base-content/70" data-note></p><div class="mt-1 flex gap-1" data-tools hidden><button class="btn btn-ghost btn-xs" type="button" data-copy-answer>Copy</button><button class="btn btn-ghost btn-xs" type="button" data-again>Try again</button><button class="btn btn-ghost btn-xs" type="button" data-report>Report</button></div></article>');
    item.dataset.answer = id;
    item.querySelector("h2").textContent = model;
    return item;
  }

  function read(item, id) {
    var body = $("body", item), note = $("note", item), paragraph = null, over = false;
    note.textContent = "Thinking...";
    send.hidden = true; stop.hidden = false;
    var stream = new EventSource("/chat/" + chat + "/answers/" + id);
    writing = { id: id, stream: stream };
    function finish(state) {
      over = true;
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
    post("/chat", { text: text, model: form.elements.model.value, chat: chat }).then(function (made) {
      var fresh = chat === 0;
      chat = made.chat;
      var empty = $("empty");
      if (empty) empty.remove();
      box.value = "";
      var used = document.querySelector("[data-used]");
      if (used) used.textContent = Number(used.textContent) + 1;
      list.append(question(text));
      var item = answerBox(made.answer, made.model);
      list.append(item);
      if (fresh) {
        var link = element('<li><a class="block truncate rounded-field bg-base-200 px-3 py-2 text-sm font-medium" aria-current="page"></a></li>');
        link.firstElementChild.href = "/chat/" + chat;
        link.firstElementChild.textContent = made.title;
        document.querySelector("[data-titles]").prepend(link);
      }
      toEnd(true);
      read(item, made.answer);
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
    post("/chat/" + chat + "/again", { message: questionId, text: text || "", model: form.elements.model.value }).then(function () { location.reload(); }).catch(complain);
  }

  list.addEventListener("click", function (event) {
    var button = event.target.closest("button");
    if (!button) return;
    var item = button.closest("article");
    if (button.hasAttribute("data-copy-code")) copy(button, button.parentElement.querySelector("code").textContent);
    else if (button.hasAttribute("data-copy-answer")) copy(button, $("body", item).innerText);
    else if (button.hasAttribute("data-edit")) askFor("Change your message", "What came after it is replaced by a new answer.", $("text", item).textContent, "Send", function (text) { again(item.dataset.question, text); });
    else if (button.hasAttribute("data-again")) {
      var before = item.previousElementSibling;
      // A question asked just now has no number on the page yet: the page read again has it.
      if (before && before.dataset.question) again(before.dataset.question);
      else location.href = "/chat/" + chat;
    } else if (button.hasAttribute("data-report")) askFor("Report this answer", "Maintainers will see this answer and your reason. They will not see your question.", "", "Report", function (reason) {
      post("/chat/" + chat + "/answers/" + item.dataset.answer + "/report", { reason: reason }).then(function () { $("note", item).textContent = "Reported. Thank you."; }).catch(complain);
    });
  });

  function copy(button, text) {
    navigator.clipboard.writeText(text).then(function () {
      var label = button.textContent;
      button.textContent = "Copied";
      setTimeout(function () { button.textContent = label; }, 1500);
    }, function () { complain(new Error("The browser did not allow copying.")); });
  }

  var rename = $("rename");
  if (rename) rename.addEventListener("click", function () {
    askFor("Rename this chat", "", $("title").textContent, "Rename", function (title) {
      post("/chat/" + chat + "/title", { title: title.slice(0, 100) }).then(function () { location.reload(); }).catch(complain);
    });
  });
  var remove = $("delete-chat");
  if (remove) remove.addEventListener("submit", function (event) { if (!confirm("Delete this chat for good?")) event.preventDefault(); });

  document.querySelectorAll("[data-search]").forEach(function (search) {
    search.addEventListener("input", function () {
      var wanted = search.value.toLowerCase();
      document.querySelectorAll("[data-titles] li").forEach(function (line) { line.hidden = line.textContent.toLowerCase().indexOf(wanted) < 0; });
    });
  });

  // On a phone the list of chats moves into the drawer.
  var drawer = $("drawer-slot"), chats = document.querySelector("[data-chat-list]"), home = chats.parentElement;
  var wide = matchMedia("(min-width: 48rem)");
  function place() {
    (wide.matches ? home : drawer).append(chats);
    chats.classList.toggle("h-[calc(100dvh-4rem)]", wide.matches);
    chats.classList.toggle("max-h-80", !wide.matches);
  }
  wide.addEventListener("change", place);
  place();

  // Answers that did not end well say so. A new one (after "Try again") is read now.
  list.querySelectorAll("[data-answer]").forEach(function (item) {
    if (item.dataset.state === "pending") { $("tools", item).hidden = true; read(item, item.dataset.answer); }
    else $("note", item).textContent = NOTES[item.dataset.state] || "";
  });
  toEnd(true);
})();
