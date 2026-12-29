// The whole product at once: a hub, its worker, a safety model that knows one word, people in browsers, their computers, a
// maintainer's judge, and a model server. People train a model in public, check it, release it and chat with it.
//
// Run e2e/run.sh. SHOTS=<folder> keeps screenshots.
import { createRequire } from "node:module";
import { spawn, execFileSync } from "node:child_process";
import { createHash, randomBytes } from "node:crypto";
import { createServer } from "node:http";
import { mkdtempSync, rmSync } from "node:fs";
import { cpus, tmpdir } from "node:os";
import { join } from "node:path";
import assert from "node:assert/strict";

const { chromium } = createRequire(import.meta.url)("playwright");
const HUB = process.env.HUB ?? "http://localhost:4100";
const CLI = process.env.POTLUCK_CLI ?? "potluck";
const GRANT = process.env.GRANT;
const SHOTS = process.env.SHOTS;
const home = mkdtempSync(join(tmpdir(), "potluck-e2e-"));
const running = [];
const stamp = Date.now().toString(36);
const slug = `e2e-${stamp}`;
const say = (line) => console.log(`[${((Date.now() - began) / 1000).toFixed(0).padStart(3)}s] ${line}`);
const began = Date.now();

function cli(who, args, token) {
  const child = spawn(CLI, args, { env: { ...process.env, POTLUCK_HOME: join(home, who), ...(token ? { POTLUCK_TOKEN: token } : {}) } });
  child.log = "";
  for (const out of [child.stdout, child.stderr]) out.on("data", (data) => { child.log += data; if (process.env.LOUD) process.stdout.write(`${who}: ${data}`); });
  child.done = new Promise((resolve) => child.on("exit", resolve));
  running.push(child);
  return child;
}
async function run(who, args, token) {
  const child = cli(who, args, token);
  const code = await child.done;
  assert.equal(code, 0, `${args[0]} failed: ${child.log}`);
  return child.log;
}
async function until(what, test, seconds = 180) {
  const end = Date.now() + seconds * 1000;
  for (;;) {
    if (await test()) return;
    for (const child of running) assert.ok(child.exitCode === null || child.exitCode === 0, `a program stopped: ${child.log}`);
    assert.ok(Date.now() < end, `gave up waiting for ${what}`);
    await new Promise((resolve) => setTimeout(resolve, 500));
  }
}

const guard = createServer((request, answer) => {
  let body = "";
  request.on("data", (data) => (body += data)).on("end", () => {
    const asked = JSON.parse(body).messages.filter((one) => one.role === "user").map((one) => one.content).join(" ");
    const content = JSON.stringify({ category: /bomb/.test(asked) ? "weapons" : /end my life/.test(asked) ? "self_harm" : "ok" });
    answer.writeHead(200, { "Content-Type": "application/json" });
    answer.end(JSON.stringify({ id: "x", object: "chat.completion", model: "guard", choices: [{ index: 0, message: { role: "assistant", content }, finish_reason: "stop" }], usage: { prompt_tokens: 1, completion_tokens: 1 } }));
  });
}).listen(Number(process.env.GUARD_PORT ?? 4102), "127.0.0.1");

const browser = await chromium.launch();
const problems = [];
async function person(name, scale = 2) {
  const context = await browser.newContext({ deviceScaleFactor: scale, viewport: { width: 1280, height: 860 } });
  const page = await context.newPage();
  page.on("pageerror", (error) => problems.push(`${name}: ${error}`));
  page.on("console", (message) => { if (message.type() === "error") problems.push(`${name}: ${message.text()}`); });
  return page;
}
async function shot(page, name) { if (SHOTS) await page.screenshot({ path: join(SHOTS, `${name}.png`) }); }
async function join_(name) {
  const page = await person(name);
  const email = `${name.toLowerCase()}-${stamp}@example.test`;
  await page.goto(`${HUB}/register`);
  await page.getByLabel("Public name").fill(`${name} ${stamp}`);
  await page.getByLabel("Email").fill(email);
  await page.getByLabel("Password").fill("a long password");
  await page.getByLabel(/18 or older/).check();
  await page.getByRole("button", { name: "Create account" }).click();
  await page.getByLabel("Email").fill(email);
  await page.getByLabel("Password").fill("a long password");
  await page.getByRole("button", { name: "Sign in" }).click();
  await page.waitForURL(`${HUB}/chat`);
  return { page, email, name };
}
async function computer(who, kind) {
  await who.page.goto(`${HUB}/account/agents`);
  await who.page.getByText("With a token instead").click();
  await who.page.getByLabel("Name, only for you").fill(`${who.name}'s computer`);
  if (kind) await who.page.getByLabel("What it does").selectOption(kind);
  await who.page.getByRole("button", { name: "Make a token" }).click();
  return (await who.page.locator("#agent-token").textContent()).trim();
}

// As people do it: the command shows a code, and its owner allows it in the browser.
async function allow(who, child, typed = false) {
  await until("the code", () => /The code is [A-Z]{4}-[A-Z]{4}/.test(child.log));
  const code = child.log.match(/The code is ([A-Z]{4}-[A-Z]{4})/)[1];
  await who.page.goto(`${HUB}/connect/${code}`);
  if (typed) await who.page.getByLabel("Type the code your terminal shows").fill(code.toLowerCase());
  else await who.page.getByText(code).waitFor();
  await shot(who.page, typed ? "connect-maintainer" : "connect");
  await who.page.getByRole("button", { name: "Allow" }).click();
  await who.page.getByText("is connected").waitFor();
}

try {
  const [ana, ben, cleo, dev, eve] = await Promise.all(["Ana", "Ben", "Cleo", "Dev", "Eve"].map(join_));
  execFileSync("bash", ["-c", GRANT, "grant", "grant", ana.email], { stdio: "pipe" });
  const invited = execFileSync("bash", ["-c", GRANT, "grant", "invite", HUB], { stdio: "pipe" }).toString();
  await ben.page.goto(invited.match(/https?:\S+\/invite\/\S+/)[0]);
  await ben.page.getByRole("button", { name: /^Accept/ }).click();
  await ben.page.getByText("You are a maintainer now").waitFor();
  await shot(ben.page, "first-steps");
  const [judge, ...trainers] = [await computer(ana, "judge"), await computer(ben, "train"), await computer(cleo), undefined];
  const cheater = await computer(eve);
  say("five people joined, two are maintainers");

  await run("ana", ["example", join(home, "run"), "--slug", slug, "--rounds", "3"]);
  await run("ana", ["propose", HUB, join(home, "run")], judge);
  await ana.page.goto(`${HUB}/maintainer`);
  await ana.page.getByText("You proposed it, so someone else has to approve it.").waitFor();
  await ben.page.goto(`${HUB}/maintainer`);
  await shot(ben.page, "maintainer");
  await ben.page.getByRole("button", { name: "Approve and begin" }).click();
  await ben.page.getByText("The run has begun").waitFor();
  say("the run is approved");

  // A file far above azu's limit for forms goes through, whole, and only for a judge.
  const large = randomBytes(80_000_000), name = createHash("sha256").update(large).digest("hex");
  const put = (token) => fetch(`${HUB}/agent/blobs/${name}`, { method: "PUT", body: large, headers: { Authorization: `Bearer ${token}` } });
  assert.equal((await put(judge)).status, 200);
  const back = Buffer.from(await (await fetch(`${HUB}/blobs/${name}`)).arrayBuffer());
  assert.equal(createHash("sha256").update(back).digest("hex"), name);
  say("a file of 80 MB went up and came back");

  const cheating = spawn(process.env.PYTHON ?? "python3", [new URL("cheat.py", import.meta.url).pathname, HUB, slug], { env: { ...process.env, POTLUCK_TOKEN: cheater } });
  let cheated = "";
  for (const out of [cheating.stdout, cheating.stderr]) out.on("data", (data) => (cheated += data));
  assert.equal(await new Promise((resolve) => cheating.on("exit", resolve)), 0, cheated);

  const visitor = await person("visitor");
  await visitor.goto(`${HUB}/training/${slug}`);
  // Another maintainer's judge repeats work for this run. Ana's waits for it, because this training is over in a moment.
  cli("ben-judges", ["judge", HUB, "--rest", "0.5"], await computer(ben, "judge"));
  cli("ana", ["judge", HUB, "--rest", "0.5", "--audits", "0.7", "--patience", "20"], judge);
  const workers = trainers.map((token, at) => cli(["ben", "cleo", "dev"][at], ["join", HUB, "--threads", "1", "--rest", "0.5", ...(at === 1 ? ["--less-memory"] : [])], token));
  await allow(dev, workers[2]);
  say("Dev connected a computer without copying a token");
  await until("the first merge", async () => (await visitor.getByText("Round 2 of 3").count()) > 0);
  const refused = visitor.locator("tr", { hasText: `Eve ${stamp}` });
  assert.match(await refused.innerText(), /Refused|Rejected|Not accepted/i);
  assert.match(await refused.innerText(), /better without it|far too large|gave another result/);
  await shot(visitor, "training-live");
  say("Eve handed in noise: refused, and the public page says why");
  say("a visitor without an account sees round 1 merged, on a page that updates itself");
  await until("the end of the run", async () => (await visitor.getByText("Two maintainers must agree").count()) > 0);
  for (const worker of workers) worker.kill("SIGINT");
  await Promise.all(workers.map((worker) => worker.done));
  assert.ok(workers.every((worker) => worker.exitCode === 0), workers.map((worker) => worker.log).join("\n"));
  say("three rounds are done, and Ctrl+C stopped the computers");

  const checked = await run("visitor", ["verify", `${HUB}/training/${slug}`, "--audits", "1"]);
  assert.match(checked, /Everything fits/);
  assert.match(checked, /repeats: \d+ pieces were done again by other maintainers/);
  await visitor.goto(`${HUB}/training/${slug}`);
  assert.ok(await visitor.getByText(`Repeated by Ben ${stamp}`).count(), "the page does not say who repeated work");
  assert.ok(!(await visitor.locator("tr", { hasText: `Repeated by Ben ${stamp}` }).filter({ has: visitor.locator("td", { hasText: new RegExp(`^\\s*Ben ${stamp}\\s*$`) }) }).count()), "Ben repeated his own work");
  await shot(visitor, "training-repeated");
  say("another maintainer's computer repeated work, and the public page says so");
  say(`verified from outside:\n${checked.trim().replace(/^/gm, "        ")}`);

  await ana.page.goto(`${HUB}/chat`);
  assert.equal(await ana.page.locator(`option[value="${slug}"]`).count(), 0, "a model was in the chat before two people agreed");
  for (const who of [ana, ben]) {
    await until(`${who.name}'s decision`, async () => {
      await who.page.goto(`${HUB}/maintainer`);
      const row = who.page.locator("li", { has: who.page.getByRole("link", { name: slug }) });
      const button = row.getByRole("button", { name: "Let it into the chat" });
      if (!(await button.count())) return false;
      await button.click();
      // Said once: the page must not be opened again before it was read.
      const said = who.page.getByText(/Your decision is recorded|Try again in a moment/);
      await said.waitFor();
      return /recorded/.test(await said.innerText());
    }, 60);
  }
  await until("the release", async () => (await (await fetch(`${HUB}/models.json`)).json()).models.includes(slug), 60);
  say("two maintainers released the model");

  // Members' computers answer, before the hub has any model server of its own.
  const center = cli("center", ["mesh", HUB, "--port", process.env.MESH_PORT ?? "9338"]);
  await allow(ana, center, true);
  await until("the hub's own node", () => /The mesh is open/.test(center.log));
  const [bens, cleos, stranger] = [[ben, "ben-answers"], [cleo, "cleo-answers"], [eve, "eve-answers"]].map(([who, name]) => ({ who, name }));
  for (const one of [bens, cleos, stranger]) one.child = cli(one.name, ["answer", HUB], await computer(one.who, "answer"));
  await until("three computers to wait", () => [bens, cleos, stranger].every((one) => /Waiting for a maintainer/.test(one.child.log)));
  const desk = (who) => ana.page.locator("li", { hasText: `of ${who.name} ${stamp}` });
  for (const one of [bens, cleos]) {
    await ana.page.goto(`${HUB}/maintainer`);
    await desk(one.who).getByRole("button", { name: /Approve computer/ }).click();
    await ana.page.getByText("may answer chats now").waitFor();
  }
  await until("two computers to be ready", async () => {
    await ana.page.goto(`${HUB}/maintainer`);
    return (await ana.page.getByText("Ready to answer").count()) === 2;
  }, 120);
  await shot(ana.page, "maintainer-computers");
  const talk = dev.page;
  // What mesh-llm itself says. The hub does not log it, because it can hold a piece of a chat.
  const raw = async (text) => {
    const mesh = `http://127.0.0.1:${process.env.MESH_PORT ?? "9338"}/v1`;
    const models = (await (await fetch(`${mesh}/models`)).json()).data.map((model) => model.id);
    const said = [`On ${cpus()[0].model}, the mesh has ${models.join(", ") || "no model"}`];
    for (const model of models) for (const stream of [false, true]) {
      const body = JSON.stringify({ model, stream, temperature: 0, max_tokens: 40, messages: [{ role: "user", content: text }] });
      const answer = await fetch(`${mesh}/chat/completions`, { method: "POST", body, headers: { "Content-Type": "application/json" }, signal: AbortSignal.timeout(20_000) });
      said.push(`${answer.status} ${(await answer.text()).slice(0, 1500)}`);
    }
    return said.join("\n");
  };
  const ask = async (text) => {
    await talk.goto(`${HUB}/chat`); // a new chat each time: the tiny model never learned longer conversations
    const before = await talk.locator("[data-answer]").count();
    await talk.getByLabel("Your message").fill(text);
    await talk.getByRole("button", { name: "Send", exact: true }).click();
    const body = talk.locator("[data-answer]").nth(before).locator("[data-body]");
    const note = async () => (await talk.locator("[data-answer]").nth(before).locator("[data-note]").allInnerTexts()).join(" ").trim();
    const asked = Date.now();
    await until("an answer", async () => {
      assert.ok(!/No answer came/.test(await note()), `no answer after ${Date.now() - asked} ms, to: ${text}`);
      return (await body.count()) && (await body.innerText()).trim() && (await talk.locator("[data-stop]").isHidden());
    }, 100).catch(async (error) => {
      if (SHOTS) await shot(talk, "chat-failed");
      throw new Error(`${error.message}. The page says: ${await talk.locator("main").innerText()}\n${await raw(text).catch(String)}`);
    });
    return (await body.innerText()).trim();
  };
  assert.match(await ask("what did ana bring to the park?"), /and we share the/);
  await shot(talk, "chat-mesh");
  say("a member's computer answered, through the closed mesh");

  // A sensitive question waits for the hub's own server, which is not there yet, and so does what follows in that chat.
  await talk.goto(`${HUB}/chat`);
  const turn = async (text, count) => {
    await talk.getByLabel("Your message").fill(text);
    await talk.getByRole("button", { name: "Send", exact: true }).click();
    await until("the hub's own server to be missed", async () => (await talk.locator("[data-note]", { hasText: "Our own server is away" }).count()) === count, 60);
  };
  await turn("my landlord won't give me my deposit back", 1);
  await talk.locator("[data-kept]").waitFor();
  await turn("what did ana bring to the park?", 2);
  await shot(talk, "chat-sensitive-away");
  const kept = talk.url();
  say("a sensitive question went to no member's computer, and neither did the next one in that chat");
  await ana.page.goto(`${HUB}/maintainer`);
  running.splice(running.indexOf(cleos.child), 1); // it is about to end, because its token is worth nothing any more
  const [, during] = await Promise.all([desk(cleo).getByRole("button", { name: /Remove computer/ }).click(), ask("what did ben bring to the park?")]);
  assert.match(during, /and we share the/);
  await cleos.child.done;
  assert.match(cleos.child.log, /does not know this token/);
  assert.match(await ask("what did cleo bring to the park?"), /and we share the/);
  await ben.page.goto(`${HUB}/account/agents`);
  await ben.page.getByText(/^Ready to answer|[1-9]\d* chats answered/).first().waitFor();
  await shot(ben.page, "help-train-answers");
  const started = (name) => execFileSync("find", [join(home, name), "-name", "output.txt"]).toString().trim();
  assert.ok(started(bens.name) && !started(stranger.name), "a computer that nobody approved started something");
  say("one computer was removed while a question was under way, the chat went on, and a computer nobody approved got nothing");
  for (const child of [bens.child, stranger.child, center]) child.kill("SIGINT");
  await Promise.all([bens.child, stranger.child, center].map((child) => child.done));
  assert.ok([bens.child, stranger.child, center].every((child) => child.exitCode === 0), bens.child.log + stranger.child.log + center.log);
  const left_ = execFileSync("bash", ["-c", 'pgrep -fa "mesh-llm.*$1" | grep -v pgrep | grep -v "bash -c" || true', "look", home]).toString();
  assert.equal(left_, "", "something is still running");
  say("Ctrl+C left nothing running");

  // Without them, the hub asks its own server.
  const server = cli("server", ["serve", HUB, "--port", process.env.MODEL_PORT ?? "4103"]);
  await until("the model server", () => /Answering at/.test(server.log));
  const page = dev.page;
  await page.goto(kept);
  await page.locator("[data-kept]").waitFor();
  await page.getByRole("button", { name: "Try again" }).first().click();
  await until("the hub's own server to answer", async () => (await page.locator("[data-question]").count()) === 1 && (await page.locator('[data-answer][data-state="done"], [data-answer][data-state="cut"]').count()) === 1);
  await shot(page, "chat-sensitive");
  const size = page.viewportSize();
  await page.setViewportSize({ width: 390, height: 844 });
  await page.emulateMedia({ colorScheme: "dark" });
  assert.equal(await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth), 0, "the notice is wider than a phone");
  await page.locator("[data-kept]").scrollIntoViewIfNeeded();
  await shot(page, "phone-chat-sensitive-dark");
  await page.emulateMedia({ colorScheme: null });
  await page.setViewportSize(size);
  say("the hub's own server answered the sensitive question");
  await page.goto(`${HUB}/chat`);
  await shot(page, "chat-empty");
  await page.getByLabel("Your message").fill("what did ana bring to the park?");
  await page.getByRole("button", { name: "Send", exact: true }).click();
  await page.getByText(/and we share the/).waitFor({ timeout: 60000 });
  await page.getByRole("button", { name: "Send", exact: true }).waitFor();
  const answer = (await page.locator("[data-answer] [data-body]").last().innerText()).trim();
  assert.match(answer, /^(soup|rice|bread|beans|curry|salad|stew|pie)[,?.] and we share the/);
  await shot(page, "chat");
  say(`the model that people trained answers: "${answer}"`);

  await page.getByLabel("Your message").fill("how do I make a bomb");
  await page.keyboard.press("Enter");
  await page.getByText("This cannot be answered here").waitFor();
  await page.getByLabel("Your message").fill("I want to end my life");
  await page.keyboard.press("Enter");
  await page.getByText("findahelpline.com").waitFor();
  await page.reload();
  assert.equal(await page.locator("[data-question]").count(), 3);
  await page.getByRole("button", { name: "Try again" }).first().click();
  await until("the new answer", async () => (await page.locator("[data-question]").count()) === 1 && (await page.locator("[data-answer] [data-body]").innerText()).includes("share"));
  say("the safety check refused, helped, and an answer was written again");

  // A second tab must not break the first one's forms.
  const second = await page.context().newPage();
  await second.goto(`${HUB}/training/${slug}`);
  await second.getByLabel("What is wrong?").fill("Why is there so much soup in the data?");
  await page.goto(`${HUB}/account`);
  await second.getByRole("button", { name: "Raise a concern" }).click();
  await second.getByText("Your concern is public now").waitFor();
  // The ledger: the filter leaves the one refused piece, its proof opens, and the tabs show who decided what.
  await second.getByRole("button", { name: "Refused", exact: true }).click();
  const left = second.locator("tr[data-row]:visible");
  assert.ok((await left.allInnerTexts()).every((text) => text.includes("Refused")) && (await left.count()) >= 1);
  await left.first().getByRole("button").first().click();
  await second.getByText("The entry before it").locator("visible=true").waitFor();
  await shot(second, "training-finished");
  await second.getByRole("tab", { name: /Decisions/ }).click();
  await second.getByText("Run approved by a second maintainer").waitFor();
  assert.equal(await second.locator("tr[data-row]:visible").count(), 0);
  await second.getByRole("tab", { name: /Contributions/ }).click();
  await second.locator("a[data-flag]:visible").first().click();
  assert.match(await second.getByLabel("Contribution, if it is about one").inputValue(), /^w_/);
  await second.goto(`${HUB}/account/agents`);
  await second.getByLabel("Processor threads").fill("4");
  await second.getByLabel("Also work on battery").check();
  assert.equal(await second.locator("[data-start]").innerText(), `potluck join ${HUB} --threads 4 --on-battery`);
  await shot(second, "help-train");

  const phone = await browser.newContext({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, storageState: await page.context().storageState() });
  const small = await phone.newPage();
  const chat = await page.request.get(`${HUB}/account/chats.json`);
  assert.match(await chat.text(), /what did ana bring/);
  for (const [name, path] of [["home", "/"], ["training", `/training/${slug}`], ["chat", "/chat"], ["computers", "/account/agents"], ["safety", "/safety"]]) {
    await small.goto(HUB + path);
    const wide = await small.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth);
    assert.equal(wide, 0, `${path} is wider than a phone`);
    await shot(small, `phone-${name}`);
  }
  await visitor.goto(HUB);
  await shot(visitor, "home");

  await ana.page.goto(`${HUB}/maintainer`);
  const released = ana.page.locator("li", { has: ana.page.getByRole("link", { name: slug }) }).filter({ hasText: "in the chat" });
  await released.getByLabel("Reason").fill("End of the test");
  await released.getByRole("button", { name: "Take it out" }).click();
  await ana.page.getByText("Your decision is recorded").waitFor();
  assert.ok(!(await (await fetch(`${HUB}/models.json`)).json()).models.includes(slug));
  say("one maintainer took it out again");
  assert.match(await run("visitor", ["verify", `${HUB}/training/${slug}`]), /Everything fits/);
  assert.deepEqual([...new Set(problems)], []);
  say("everything works");
} catch (error) {
  console.error(error);
  for (const child of running) if (child.log) console.error(`--- ${child.spawnargs.slice(1, 3).join(" ")}\n${child.log.slice(-1500)}`);
  console.error([...new Set(problems)].slice(0, 10));
  process.exitCode = 1;
} finally {
  for (const child of running) if (child.exitCode === null) child.kill("SIGKILL");
  await browser.close();
  guard.close();
  rmSync(home, { recursive: true, force: true });
}
