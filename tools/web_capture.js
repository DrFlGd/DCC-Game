#!/usr/bin/env node
// Boots the browser build in headless Chromium (Playwright) and screenshots it.
//
// Usage (from the repository root, after exporting the "Web" preset):
//   node tools/web_capture.js --serve builds/web [--seed 5150] [--out DIR]
//   node tools/web_capture.js --url https://drflgd.github.io/DCC-Game/pr-12/ [--out DIR]
//
// --serve DIR starts a small static server for DIR (correct .wasm MIME type, no
// special headers: the Web preset is single-threaded). --url points at any
// deployed build instead. Shots are 1x at --size (default 1280x720, the 640x360
// canvas at a whole-number 2x; a page like 960x540 shows the fractional
// fallback the browser build uses when whole numbers would waste the page):
//   web-01-title.png        title screen after boot
//   web-02-first-room.png   a seeded run (seed typed on the title screen)
//   web-03-pause.png        Esc: the pause menu
//   web-04-level-up.png     F9 (debug key): the level-up overlay
// It also writes web-console.log and exits non-zero if the page throws, the
// engine logs "SCRIPT ERROR" / "ERROR:", or the game never boots. Input is real
// keyboard input, so the browser shots can only reach what keys reach; the
// scripted combat shots come from tools/capture.sh (Godot under Xvfb).
// Needs Playwright with Chromium (require('playwright')); WebGL 2 runs on
// SwiftShader, so no GPU is needed.
"use strict";

const fs = require("fs");
const http = require("http");
const path = require("path");

const MIME = {
  ".html": "text/html; charset=utf-8",
  ".js": "text/javascript; charset=utf-8",
  ".wasm": "application/wasm",
  ".pck": "application/octet-stream",
  ".png": "image/png",
  ".svg": "image/svg+xml",
  ".json": "application/json",
  ".ico": "image/x-icon",
};

function parseArgs(argv) {
  const opts = { seed: 5150, out: "captures/web", size: "1280x720", url: "", serve: "",
    port: 0, bootTimeout: 90000 };
  for (let i = 0; i < argv.length; i++) {
    const key = argv[i];
    const next = () => {
      if (i + 1 >= argv.length) throw new Error(`${key} needs a value`);
      return argv[++i];
    };
    if (key === "--seed") opts.seed = parseInt(next(), 10);
    else if (key === "--out") opts.out = next();
    else if (key === "--size") opts.size = next();
    else if (key === "--url") opts.url = next();
    else if (key === "--serve") opts.serve = next();
    else if (key === "--port") opts.port = parseInt(next(), 10);
    else if (key === "--boot-timeout") opts.bootTimeout = parseInt(next(), 10) * 1000;
    else if (key === "-h" || key === "--help") {
      console.log(fs.readFileSync(__filename, "utf8").split("\n").slice(1, 21)
        .map((l) => l.replace(/^\/\/ ?/, "")).join("\n"));
      process.exit(0);
    } else throw new Error(`unknown argument ${key}`);
  }
  if (!opts.url && !opts.serve) throw new Error("pass --serve DIR or --url URL");
  if (!Number.isInteger(opts.seed) || opts.seed < 1) throw new Error("--seed must be a whole number >= 1");
  const m = /^(\d+)x(\d+)$/.exec(opts.size);
  if (!m) throw new Error("--size must look like 1280x720");
  opts.width = parseInt(m[1], 10);
  opts.height = parseInt(m[2], 10);
  return opts;
}

function serve(dir, port) {
  const root = path.resolve(dir);
  if (!fs.existsSync(path.join(root, "index.html"))) {
    throw new Error(`${root}/index.html not found; export the "Web" preset first`);
  }
  const server = http.createServer((req, res) => {
    const urlPath = decodeURIComponent(new URL(req.url, "http://x").pathname);
    let file = path.normalize(path.join(root, urlPath));
    if (!file.startsWith(root)) {
      res.writeHead(403).end();
      return;
    }
    if (fs.existsSync(file) && fs.statSync(file).isDirectory()) file = path.join(file, "index.html");
    fs.readFile(file, (err, data) => {
      if (err) {
        res.writeHead(404).end("not found");
        return;
      }
      res.writeHead(200, { "Content-Type": MIME[path.extname(file)] || "application/octet-stream" });
      res.end(data);
    });
  });
  return new Promise((resolve) => server.listen(port, "127.0.0.1", () => resolve(server)));
}

async function main() {
  const opts = parseArgs(process.argv.slice(2));
  const { chromium } = require("playwright");
  const outDir = path.resolve(opts.out);
  fs.mkdirSync(outDir, { recursive: true });

  let server = null;
  let url = opts.url;
  if (opts.serve) {
    server = await serve(opts.serve, opts.port);
    url = `http://127.0.0.1:${server.address().port}/`;
  }
  console.log(`web_capture: ${url} seed ${opts.seed} -> ${outDir}`);

  const browser = await chromium.launch({
    headless: true,
    args: ["--use-angle=swiftshader", "--enable-unsafe-swiftshader", "--ignore-gpu-blocklist",
      "--autoplay-policy=no-user-gesture-required"],
  });
  const logLines = [];
  const problems = [];
  try {
    const page = await browser.newPage({
      viewport: { width: opts.width, height: opts.height }, deviceScaleFactor: 1 });
    page.on("console", (msg) => {
      const line = `[${msg.type()}] ${msg.text()}`;
      logLines.push(line);
      if (/SCRIPT ERROR|^ERROR:|USER ERROR/.test(msg.text())) problems.push(line);
    });
    page.on("pageerror", (err) => {
      logLines.push(`[pageerror] ${err.message}`);
      problems.push(`pageerror: ${err.message}`);
    });

    await page.goto(url, { waitUntil: "load" });
    // Godot's shell hides #status once the engine has started.
    await page.waitForFunction(() => {
      const status = document.getElementById("status");
      return status === null || getComputedStyle(status).display === "none"
        || status.style.visibility === "hidden";
    }, null, { timeout: opts.bootTimeout });
    const failed = await page.evaluate(() => {
      const notice = document.getElementById("status-notice");
      return notice && notice.offsetParent !== null ? notice.textContent : "";
    });
    if (failed) throw new Error(`the engine did not start: ${failed}`);
    await page.waitForTimeout(2500);

    const shot = async (name) => {
      const file = path.join(outDir, name);
      await page.screenshot({ path: file });
      console.log(`  ${name}`);
    };
    const settle = (ms) => page.waitForTimeout(ms);

    await shot("web-01-title.png");
    // Focus the canvas without hitting a button (top-left corner), then type the
    // seed: New run has focus, Tab moves to the seed field, Enter submits it.
    await page.mouse.click(4, 4);
    await settle(300);
    await page.keyboard.press("Tab");
    await settle(200);
    await page.keyboard.type(String(opts.seed), { delay: 40 });
    await page.keyboard.press("Enter");
    await settle(2000);
    await shot("web-02-first-room.png");
    await page.keyboard.press("Escape");
    await settle(800);
    await shot("web-03-pause.png");
    await page.keyboard.press("Escape");
    await settle(600);
    await page.keyboard.press("F9");
    await settle(1200);
    await shot("web-04-level-up.png");
  } catch (err) {
    problems.push(String(err && err.message ? err.message : err));
  } finally {
    fs.writeFileSync(path.join(outDir, "web-console.log"), logLines.join("\n") + "\n");
    await browser.close();
    if (server) server.close();
  }
  if (problems.length > 0) {
    console.error("web_capture: FAILED\n  " + problems.join("\n  "));
    process.exit(1);
  }
  console.log(`web_capture: ok (${logLines.length} console lines in web-console.log)`);
}

main().catch((err) => {
  console.error(`web_capture: ${err.message}`);
  process.exit(2);
});
