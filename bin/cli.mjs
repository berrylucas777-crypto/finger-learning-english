#!/usr/bin/env node
// 指尖英语安装器：npx finger-learning-english [install|uninstall|build]

import { spawnSync } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { homedir, tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const REPO = "berrylucas777-crypto/finger-learning-english";
const RELEASE_ZIP = `https://github.com/${REPO}/releases/latest/download/FingerEnglish.zip`;
const APPS = join(homedir(), "Applications");
const APP = join(APPS, "FingerEnglish.app");
const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const BUNDLED_ZIP = join(ROOT, "dist", "FingerEnglish.zip");

const run = (cmd, args, options = {}) => spawnSync(cmd, args, { stdio: "inherit", ...options });
const quiet = (cmd, args) => spawnSync(cmd, args, { encoding: "utf8" });
const fail = (message) => {
  console.error(`\n✗ ${message}`);
  process.exit(1);
};

function stopApp() {
  quiet("pkill", ["-f", "FingerEnglish.app/Contents/MacOS/FingerEnglish"]);
}

function buildFromSource() {
  if (quiet("which", ["swiftc"]).status !== 0) {
    fail("从源码编译需要 Xcode 命令行工具，先运行 xcode-select --install");
  }
  console.log("正在从源码编译（约一分钟）…");
  if (run("bash", [join(ROOT, "scripts", "build.sh")]).status !== 0) fail("编译失败");
  return BUNDLED_ZIP;
}

async function obtainZip(forceBuild) {
  if (forceBuild) return buildFromSource();
  if (existsSync(BUNDLED_ZIP)) return BUNDLED_ZIP;
  console.log("正在下载指尖英语…");
  try {
    const response = await fetch(RELEASE_ZIP);
    if (!response.ok) throw new Error(`HTTP ${response.status}`);
    const zip = join(mkdtempSync(join(tmpdir(), "finger-english-")), "FingerEnglish.zip");
    writeFileSync(zip, Buffer.from(await response.arrayBuffer()));
    return zip;
  } catch (error) {
    console.log(`下载未成功（${error.message}），改为从源码编译。`);
    return buildFromSource();
  }
}

async function install(forceBuild) {
  const zip = await obtainZip(forceBuild);
  stopApp();
  mkdirSync(APPS, { recursive: true });
  rmSync(APP, { recursive: true, force: true });
  if (run("ditto", ["-x", "-k", zip, APPS]).status !== 0) fail("解压失败");
  run("open", [APP]);

  const hasClaude = quiet("/bin/zsh", ["-lic", "command -v claude"]).status === 0;
  console.log(`
✓ 指尖英语已安装到 ${APP}，并已在菜单栏启动（书本图标）。

接下来：
  1. 在弹出的「设置与权限」窗口里开启「辅助功能」和「录屏与系统录音」，再点「重启指尖英语」
  2. 选中任意英文，按 ⌥D
${hasClaude ? "" : `
还需要 Claude Code（讲解由它提供）：
  npm install -g @anthropic-ai/claude-code
  claude        # 按提示登录，然后重启指尖英语
`}`);
}

function uninstall() {
  stopApp();
  rmSync(APP, { recursive: true, force: true });
  console.log(`✓ 已移除 ${APP}
收藏和配置保留在 ~/Library/Application Support/FingerEnglish，需要清空时手动删除这个文件夹。`);
}

if (process.platform !== "darwin") fail("指尖英语是 macOS 应用，请在 Mac 上运行。");

const command = process.argv[2] ?? "install";
switch (command) {
  case "install":
    await install(false);
    break;
  case "build":
    await install(true);
    break;
  case "uninstall":
    uninstall();
    break;
  default:
    console.log(`用法：
  npx finger-learning-english            安装或更新，并启动
  npx finger-learning-english build      从源码编译后安装
  npx finger-learning-english uninstall  卸载`);
}
