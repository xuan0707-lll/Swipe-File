## 桌面转写子进程

从新版根目录运行。子进程每次从标准输入读取一个 UTF-8 JSON 对象，读到 EOF 后向标准输出返回单行 JSON。调用者负责排队、重试和保存 Markdown。子进程没有监听端口，不启动旧版服务，使用临时目录处理音频，也没有第三方云模型备用路径。

### 离线联调

```sh
printf '%s' '{"url":"https://www.bilibili.com/video/BV1xx411c7mD","note":"保留开场的细节"}' | python3 -B worker/process.py --fixture
python3 -B -m unittest discover -s worker/tests -v
```

默认样本是虚构的内嵌字幕。可在命令行指定 `--fixture worker/fixtures/subtitles.json`。样本内容只读取文本元数据和内嵌字幕，忽略外部网址、图片和媒体。来自手机的数据不能选择样本或传入本机路径。

- 输入包含 `url` 和可选 `note`，其中 `url` 是手机从分享文字提取出的 HTTPS 单条作品链接。支持抖音、B 站、小红书的常见分享路径和短链。
- 成功返回 `{"status":"ready","title":"…","markdown":"…"}`。文档前置属性使用 YAML 兼容的 JSON 标量，标题不在正文重复。口播或图文正文从二级标题“视频文案转写”或“图片文字（OCR）”起算。
- 处理失败返回 `{"status":"retry","message":"…"}`。应用应区分已接收和已生成，失败时保留原始记录。无效 URL、缺少依赖、平台限制等不会因为重复请求自动解决。调用方应限制重试次数。
- 正常响应与可重试响应的进程退出码均为零，非零退出码、超时或不合法的 JSON 都需要由调用方单独处理。

### Mac 独立媒体工具

```sh
export INSPIRATION_MEDIA_ROOT=/private/tmp/inspiration-next-tools/media
sh worker/prepare-media.sh "$INSPIRATION_MEDIA_ROOT"
```

需要 uv 和可用的 Python 3.13。可用 `INSPIRATION_PYTHON` 指定其绝对路径。该脚本把固定版本的 yt-dlp 和 imageio-ffmpeg 安装到指定目录的独立虚拟环境，缓存也在该目录。首次准备需要联网，缓存完整后可加 `UV_OFFLINE=1` 重复执行。开发用临时路径可能会被系统清理。打包时需使用受应用控制的目录，不能信任共享临时路径里的可执行文件。媒体工具和模型遵循各自的许可，发布前需核验分发条件。

去掉 `--fixture` 后，程序会尝试读取平台公开资源。先查找可用的中文字幕，再按需调用本机 Whisper。受网络、登录、短链、平台结构和媒体域名变更影响，实际请求可能失败。单次音轨最长 60 分钟。Apple 芯片 Mac 使用 MLX 转写和 Vision 识字。Windows 使用下文的 whisper.cpp、llama.cpp 和系统文字识别。

Whisper 使用 Hugging Face 标准缓存中的 `mlx-community/whisper-large-v3-turbo`，默认用 uv 在离线模式调用已准备的模型环境。也可用 `INSPIRATION_MLX_PYTHON` 指向含 mlx-whisper 的专用 Python 解释器。可选 `INSPIRATION_TEXT_MODEL` 与 `INSPIRATION_VISION_MODEL` 指向本地可用的 MLX 文本和视觉模型，分别需要 mlx-lm、mlx-vlm。Mac 预览版在存在独立分析环境时自动查找本机缓存中的 Qwen3-1.7B-4bit 和 Qwen3-VL-2B-Instruct-4bit。模型仅从本机加载。文字模型会按顺序处理所有分段，综合生成概要，并按话题生成大纲。格式校验未通过时改用逐行格式再试一次，失败时不以截取原句填充。可以单独用 --digest 处理本地正文，不会请求原平台。只有 --visual 模式会取样视频画面、调用视觉模型。离线样本不加载模型。

新版 Mac 通过设置安装的模型共用 `Runtime/mlx`，保留旧环境兼容。MLX Whisper 读取 safetensors，省去权重转换才用到的 PyTorch。以下仅用于从源码运行时准备独立的 `.runtime/analysis`。构建前可以在项目根目录执行以下命令准备依赖，模型权重需已在本机缓存。

~~~sh
uv venv --python 3.13 .runtime/analysis
uv pip install --python .runtime/analysis/bin/python --only-binary :all: -r worker/analysis-requirements.txt
~~~

封面转为 JPEG 后在进程输出的可选字段 `cover` 中按 Base64 编码返回。文案库存图时校验内容散列与 Markdown 引用。只有桌面端的“补齐画面与资料”会传入 `--enrich` 和当前正文。手机端无法向子进程指定文件路径。

### Mac 合成语音验收

```sh
python3 -B worker/verify_audio.py --output "$INSPIRATION_MEDIA_ROOT/合成语音验证.md"
```

验证程序使用系统中文语音生成测试音频，替代网络素材来源，实际经过独立 ffmpeg、Whisper 和 Markdown 整理，写入一个全新文件并回读校验。需在支持 Metal 的 Mac 上运行，输出路径必须尚不存在。示例链接仅供验证 Markdown 来源字段，不会读取对应视频。这项检查不代表三个平台已完成线上实测。

本目录的处理引擎改编自同一项目的 inspiration-inbox v0.1.0-alpha.4，保留原 MIT 许可。新版运行时不导入旧项目。

### Windows 本机工具与模型下载

`windows_models.json` 列出 Windows x64 需要的每个下载：whisper.cpp 与 llama.cpp 的 CPU 版官方发行包、Gyan.dev 的 ffmpeg 正式版构建、yt-dlp 官方发行版，以及 Hugging Face 上固定版本的 GGUF 模型。每项写明地址、字节数、SHA-256 和校验值来源。`models.py` 在 Windows 上与 Mac 输出同样的 JSON 行：不带参数时输出清点结果，`--install speech|text|vision` 时输出 `message`、`done`、`total` 进度，最后一行是新的清点结果或 `error`。

文件装到 `%LOCALAPPDATA%\InspirationInboxNext\runtime`（`INSPIRATION_RUNTIME` 可指定其他绝对路径）：

```text
runtime\
  downloads\    下载中的 .part 文件，支持断点续传
  whisper\      whisper-cli.exe 与配套 DLL
  llama\        llama-completion.exe、llama-mtmd-cli.exe 与配套 DLL
  media\        ffmpeg.exe、yt-dlp.exe
  models\       ggml-large-v3-turbo-q5_0.bin、Qwen3-1.7B-Q8_0.gguf、Qwen3-VL-2B 与 mmproj
```

whisper.cpp 和 llama.cpp 各带一份不同版本的 ggml.dll，因此分放两个目录。下载完成后先核对字节数和 SHA-256，不一致时删除并报错。压缩包只解出清单列出的文件，先放入临时目录，再逐个改名到位，程序本身最后改名，因此中途失败不会留下可被启用的半套工具。重定向只允许 GitHub 发行包和 Hugging Face 的下载域名。设置 `INSPIRATION_MODEL_SET=ci` 时改用清单中 `ci_kinds` 的小模型，仅供自动验证。

Windows CI（`.github/workflows/windows-worker.yml`）按清单真实下载工具和小模型，并核对未下载的正式模型的大小与 Hugging Face SHA-256。

### Windows 概要大纲与画面识别

Windows 上 `INSPIRATION_TEXT_MODEL` 和 `INSPIRATION_VISION_MODEL` 指向 GGUF 文件，未设置时自动使用 runtime 中已校验的 Qwen3-1.7B 和 Qwen3-VL-2B。概要大纲与 Mac 共用 `material.py` 的提示词、JSON 与逐行两种格式、数字核对和抄原文检查，只是把生成交给 `llama-completion.exe`：消息按 Qwen3 对话模板（关闭思考）写入 UTF-8 提示文件，贪心解码，最多 1200 个词元。模型失败或输出不合规时不写概要和大纲，单独重试时报“本地模型没有生成完整的概要和大纲”，不会改用原文摘录。正文和用户批注中的 `<|`、`<__media__>` 会被拆开，不能结束对话轮次或插入图片。

画面识别调用 `llama-mtmd-cli.exe`，传入同目录下的 `mmproj-<模型名>-*.gguf`、按时间排列的帧和同样的中文提示，最多 650 个词元。生成达到上限时视为未完成，与 Mac 一样改用一半的帧再试一次。输出写入“画面参考”小节，格式与 Mac 相同。

### Windows 图文识字

小红书图文和封面文字在 Windows 上由 `windows_ocr.ps1` 调用系统的 Windows.Media.Ocr（Windows PowerShell 5.1，WinRT）识别，语言为中文（简体）。脚本只接收工作程序自己写入的临时图片路径，以 `-NoProfile -NonInteractive -File` 运行，不经过 shell。每张图输出识别出的各行文字及字高占图高的比例，非 ASCII 字符一律转义，与控制台代码页无关。超过引擎尺寸上限的图片先等比缩小。

`windows_ocr.py` 去掉系统在汉字之间插入的空格，保留英文单词间的空格。图文按张写入“图片文字（OCR）”，任一张读不出时整条保留待重试；封面标题沿用 `read_frames.swift --headline` 的规则：字高至少 3.5%、不以 @ 开头、不超过 60 字，并只保留不低于最大字高 54% 的前 5 行。系统没有安装中文 OCR 语言时提示用户到“时间和语言” > “语言和区域”添加中文（简体）。管理员也可以运行 `Add-WindowsCapability -Online -Name 'Language.OCR~~~zh-CN~0.0.1.0'`。

### Windows 本机转写

Windows 版在没有可用中文字幕时使用本机 whisper.cpp。未设置下文的 `INSPIRATION_MEDIA_ROOT` 时，自动使用上节下载到 runtime 中的工具和模型。Python 3.9 及以上即可运行标准库子进程。准备与电脑架构匹配的 [whisper-cli.exe](https://github.com/ggml-org/whisper.cpp/releases) 及其配套 DLL、[多语言模型](https://github.com/ggml-org/whisper.cpp/blob/master/models/README.md)、[ffmpeg.exe](https://ffmpeg.org/download.html) 和 [yt-dlp.exe](https://github.com/yt-dlp/yt-dlp/releases)。检查来源和发布方校验值，放入只有受信任用户能修改的专用目录，不需要修改系统 PATH。此步骤不会自动安装或下载模型。

```text
C:\Inspiration Tools\
  bin\
    whisper-cli.exe
    …同一发行包内的 DLL
    ffmpeg.exe
    yt-dlp.exe
  models\
    ggml-large-v3-turbo.bin
```

可用 `ggml-large-v3-turbo-q5_0.bin` 代替完整模型。两者同时存在时优先选完整模型。模型文件名用上游原名，Mac 缓存中的 safetensors 不适用。下面的设置只对当前 PowerShell 进程及子进程有效，应用启动时也要继承相同的配置。

```powershell
$env:INSPIRATION_MEDIA_ROOT = 'C:\Inspiration Tools'
py -3 -B -c "import sys; sys.path.insert(0, 'worker'); import windows_audio as w; print([w.executable(t) for t in w.TOOLS], w.model_file())"
```

各工具也可通过 `INSPIRATION_FFMPEG`、`INSPIRATION_YT_DLP`、`INSPIRATION_WHISPER_CLI` 和 `INSPIRATION_WHISPER_MODEL` 指定绝对文件路径，优先级高于总目录。不接受批处理文件。路径可以包含空格，无需在环境变量的值中添加引号。

验证时可以使用自己有权处理的本地音频，从项目根目录运行以下命令；示例假定音频长约 10 秒，正式运行时长由平台元数据提供。测试直接调用音频适配器，不通过手机提交文件路径。

```powershell
py -3 -B -c "import sys; sys.path.insert(0, 'worker'); import engine; print(engine.audio_transcription({'duration': 10}, sys.argv[1]))" 'C:\Inspiration Tools\sample.wav'
```

程序将媒体分为 16 kHz 单声道 PCM WAV，每段至多 300 秒。按 [whisper.cpp 命令行约定](https://github.com/ggml-org/whisper.cpp/blob/master/examples/cli/cli.cpp) 调用一次 `whisper-cli.exe -m 模型路径 -l zh -oj -np`，每段追加 `-f 输入文件名 -of 输出前缀`。所有参数逐项传入，禁用 shell，最多等待 600 秒。只读取按顺序生成的 UTF-8 JSON，缺少某段结果时保留任务待重试。命令行输出和本机路径不发给手机。

Mac 上的测试通过模拟的 Windows 命令行程序检查路径、参数、分段顺序、缺件和错误处理。它不衡量真实 Windows 上的推理速度或驱动兼容性。
