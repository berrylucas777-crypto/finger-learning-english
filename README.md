# 指尖英语 · Finger Learning English

> **已停止维护。** 划词翻译与 AI 讲解已有成熟的开源方案 [Easydict](https://github.com/tisfeng/Easydict)（支持划词、截图 OCR、系统词典，以及调用本机 Claude Code），推荐直接使用它：`brew install --cask easydict`。

读英文时遇到看不懂的地方，选中它，按 **⌥D**，Claude 当场讲给你听。

单词给音标、搭配、例句和记忆点；短语讲清来历和语气；长句拆出主干、从句和句式，再给一个仿写。讲完可以继续追问，也可以一键收藏。

平时它只是菜单栏里的一个小图标。

> A macOS menu bar tutor for English learners. Select any English text, press ⌥D, and Claude explains the word, phrase, or sentence structure in Chinese. Powered by your local Claude Code login.

| 长句 | 单词与追问 |
| --- | --- |
| ![长句讲解](docs/sentence.png) | ![单词讲解](docs/word.png) |

## 安装

```bash
npx github:berrylucas777-crypto/finger-learning-english
```

这条命令把应用装到 `~/Applications/FingerEnglish.app` 并启动它。更新时再运行一次同样的命令。

运行环境：

- macOS 14 或更新版本
- Node.js 18 或更新版本（用来运行安装命令）
- [Claude Code](https://claude.com/claude-code) 已安装并登录，讲解由它提供：

```bash
npm install -g @anthropic-ai/claude-code
```

```bash
claude
```

## 首次设置

启动后会弹出「设置与权限」窗口，开启「辅助功能」即可开始使用：

| 权限 | 用途 |
| --- | --- |
| 辅助功能（必需） | 读取你选中的文字（⌥D） |
| 录屏与系统录音（可选） | 识别你框选的屏幕区域（⌥S），开启后点「重启指尖英语」生效 |

系统设置的列表里搜不到指尖英语时，把「设置与权限」窗口里的应用图标直接拖进权限列表，再打开开关。

发布的安装包使用固定签名，更新后已开启的权限保持有效。自己从源码编译的版本使用临时签名，每次重新编译后在系统设置里把 FingerEnglish 的开关关掉再打开即可。

## 使用

| 快捷键 | 作用 |
| --- | --- |
| ⌥D | 讲解选中的英文 |
| ⌥S | 在屏幕上拖一个框，讲解框里的英文；单击取鼠标下的单词（需要录屏权限） |
| ⌥⇧D | 打开收藏本 |
| Esc | 关闭讲解面板（点面板以外的任何地方也会自动收起） |

- **选中即讲**：网页、PDF、飞书、微信、编辑器里的文字，选中后按 ⌥D。
- **框选屏幕**：图片、视频字幕、扫描件这类无法选中的文字，按 ⌥S 拖一个框。
- **追问**：在面板底部输入问题，比如「这里为什么用过去完成时」。
- **收藏**：点面板右上角的星标，内容连同讲解存进收藏本，收藏本支持搜索和导出 Markdown。
- **朗读**：点喇叭图标听发音。

## 配置

配置文件在 `~/Library/Application Support/FingerEnglish/config.json`，修改后重启应用生效：

```json
{
  "model": "haiku",
  "effort": "low"
}
```

| 字段 | 说明 |
| --- | --- |
| `model` | 传给 Claude Code 的模型名，默认 `haiku`（最轻量、出字最快），也可以换成 `sonnet`、`opus` |
| `effort` | 思考强度，`low` 出字最快 |
| `claudePath` | Claude Code 可执行文件的完整路径，自动查找失败时填写 |

收藏保存在同一目录的 `favorites.json`。

## 从脚本调用

应用注册了 `fingerenglish://` 链接，可以接进 Raycast、Alfred 或自己的脚本：

```bash
open "fingerenglish://explain?text=spill%20the%20beans"
```

```bash
open "fingerenglish://ask?text=给我三个例句"
```

## 工作原理

- **取词**：优先通过辅助功能接口读取选中的文字，读取失败时替你按一次 ⌘C 并随后恢复剪贴板；框选模式用 ScreenCaptureKit 截取所选区域，再用系统自带的 Vision 做文字识别。全部在本机完成。
- **讲解**：应用启动时在后台拉起两个 `claude -p` 常驻进程并提前热身，所以每次讲解约 2 秒开始出字。选段文字经由你本机的 Claude Code 发送给 Claude，使用你自己的登录和额度。
- **词典**：单个单词会先显示系统自带牛津英汉词典的简明释义，零延迟、离线可用。

## 从源码构建

需要 Xcode 命令行工具（`xcode-select --install`）。

```bash
git clone https://github.com/berrylucas777-crypto/finger-learning-english.git
```

```bash
bash scripts/dev.sh
```

`scripts/build.sh` 产出通用二进制的 `dist/FingerEnglish.app` 和 `dist/FingerEnglish.zip`，`scripts/dev.sh` 在此基础上安装到 `~/Applications` 并启动。源码在 `Sources/`，纯 Swift，零第三方依赖。

## 路线图

- 更多模型后端（Anthropic API Key、其他模型服务）
- 自定义快捷键
- 收藏本的间隔复习

## License

[MIT](LICENSE)
