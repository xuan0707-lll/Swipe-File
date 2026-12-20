part of 'controller.dart';

// Stable keys keep the initial copies identical when two new devices pair.
final _visual = NoteFormat.folder('visual');
String _h(String id) => '## ${NoteFormat.name(id)}';
String _named(String id) => '“${NoteFormat.name(id)}”';

/// A sample note with its sections in the shared display order.
String _note(Map<String, String> parts) => [
  for (final id in NoteFormat.order)
    if (parts[id] != null) '${_h(id)}\n\n${parts[id]!.trim()}',
].join('\n\n');

// Keep one shared Markdown revision per guide on every device. The App shows
// only the local instructions, until someone edits their copy.
typedef _GuidePages = Map<String, (String, String)>;
final guidePages = _pagesFor(null);
final _devicePages = <TargetPlatform, _GuidePages>{};
_GuidePages get _localPages => _devicePages.putIfAbsent(
  defaultTargetPlatform,
  () => _pagesFor(defaultTargetPlatform),
);

_GuidePages _pagesFor(TargetPlatform? platform) {
  final all = platform == null;
  final android = all || platform == TargetPlatform.android;
  final iphone = all || platform == TargetPlatform.iOS;
  final mac = all || platform == TargetPlatform.macOS;
  final windows = all || platform == TargetPlatform.windows;
  final desktop = mac || windows;
  final mobile = android || iphone;
  final welcome = [
    if (mobile)
      '首次打开手机端时，请先在“连接电脑”中完成配对，再按引导设置快捷收藏。具体步骤见“连接手机和电脑”和“一键收藏视频和图文”。',
    if (android) '在作品分享菜单中选择“复制链接”，下拉快捷设置，轻点“灵感库”。也可从系统分享列表直接选择“灵感库”。',
    if (iphone) '在作品分享菜单中选择“复制链接”，运行“存到灵感库”快捷指令，即可在原页面完成收藏。',
    if (!mobile) '如需在手机上收藏，先在“设置 → 设备连接”中生成配对码。手机配对后按引导设置快捷收藏，具体步骤见“连接手机和电脑”。',
    if (desktop)
      '在电脑上打开“设置 → 浏览器扩展”，安装并连接 Chrome 扩展后，可直接在作品页按快捷键收藏。已有分享链接时，可点击文案列表上方的写作按钮，选择“收藏链接”。',
  ].join('\n\n');
  final capture = [
    if (android) ...[
      '## 安卓快捷收藏',
      '配对后，轻点“添加灵感库快捷按钮”。Android 13 及以上版本可在系统弹窗中确认添加。若未出现弹窗或系统版本较早，请下拉展开快捷设置，点“编辑”，将“灵感库”拖到常用区域，再回到引导页点“检查是否已添加”。',
      '在作品分享菜单中选择“复制链接”，下拉快捷设置，轻点“灵感库”，收起面板后可继续浏览原页面。每复制一条链接，请先完成收藏，再复制下一条。收藏时会显示文字提示。在“设置 → 下拉快捷收藏”中开启转写通知，还可以在通知栏查看转写状态。',
      '支持系统分享的应用还可直接在分享列表中选择“灵感库”，无需复制链接。部分设备也支持长按桌面应用图标后选择“灵感库”。',
    ],
    if (iphone) ...[
      '## iPhone 后台收藏',
      '配对后，在引导页轻点“添加后台收藏快捷指令”，在系统页面确认添加。首次生成指令需要已配对的 Mac 联网并运行灵感库。若使用 Windows，可在 iPhone 的“快捷指令”中新建“存到灵感库”，依次添加“获取剪贴板”和“灵感库”两个动作，将剪贴板内容作为第二个动作的输入。',
      '在 iOS 18 及以上版本，打开控制中心，依次选择“＋ → 添加控制 → 快捷指令 → 选取”，指定“存到灵感库”。使用较早版本的系统时，可直接在“快捷指令”中运行。',
      '返回灵感库，轻点“已添加，验证并继续”。系统会复制验证文字并打开“存到灵感库”，验证会替换剪贴板，不会添加文案。如果未自动运行，请在两分钟内手动运行一次该指令。直接添加灵感库原生控件后，可返回引导页重新检测。',
      '在作品分享菜单中选择“复制链接”，运行“存到灵感库”，即可留在原视频页面。手机写入并核对链接后才会显示成功。需要查看具体失败原因时，在“设置 → 从控制中心收藏”中点“开启保存失败通知”，并允许通知横幅。',
      '如需重新配置，请打开“设置 → 从控制中心收藏”。直接搜索“灵感库”添加的原生控件会打开应用，后台收藏请选用“快捷指令”控件。',
    ],
    if (!mobile) ...[
      '## 从手机收藏',
      '在“设置 → 设备连接”中生成配对码，手机扫码后按引导设置快捷收藏。复制作品链接后，使用手机上已设置的快捷按钮，每次收藏一条。',
    ],
    '## 查看进度',
    '电脑离线时，已配对的手机会先把链接保存在“待处理”中。两台设备重新接入同一局域网后，打开手机端即可同步。电脑处理完成后，文案会显示在“全部文案”中。',
    '## 在 Chrome 中直接收藏',
    if (desktop) ...[
      '打开电脑端“设置 → 浏览器扩展”，安装并连接 Chrome 扩展。保持灵感库运行，在抖音、小红书或哔哩哔哩的作品页按默认快捷键即可收藏当前作品，无需复制链接或切换窗口。',
      if (mac) 'Mac 使用 Control + Shift + Y。首次连接请点击“连接 Chrome”。',
      if (windows) 'Windows 使用 Ctrl + Shift + Y。首次连接请点击“连接浏览器”。',
      '电脑确认入队后，网页会显示“已加入待处理”。如需更改网页快捷键，请在 Chrome 地址栏中输入 chrome://extensions/shortcuts。',
      '## 通过剪贴板收藏',
      '未安装扩展或在其他应用中浏览时，可在分享菜单中选择“复制链接”，再按全局快捷键。组合键可在“设置 → 通用”中更改。',
      if (mac) 'Mac 默认使用 Control + Option + V。',
      if (windows) 'Windows 默认使用 Ctrl + Alt + 空格。',
    ] else
      '电脑端的“设置 → 浏览器扩展”提供 Chrome 扩展。完成连接后，可在电脑的作品页直接按快捷键收藏，无需复制链接。',
    '已有链接时，也可在“收藏链接”中粘贴分享内容，并在“我的备注”中填写收藏原因。',
  ].join('\n\n');
  final reception = [
    '电脑需保持唤醒并运行灵感库，完全退出应用或让电脑睡眠会暂停接收与处理。',
    if (mac) 'Mac 开启接收后，关闭窗口仍可接收新任务。按 ⌘Q 可退出应用。',
    if (windows) 'Windows 开启接收后，关闭窗口会让应用留在通知区域。右键点击通知区域图标可退出应用。',
  ].join('\n\n');
  final folders = [
    '侧栏的“来源”按平台列出抖音、小红书和哔哩哔哩的收藏。笔记移到别的文件夹后，仍能在对应的来源里找到。',
    '## 创建与移动',
    if (mobile) '在手机上轻点左上角标题，或从首页左边缘向右滑动打开侧栏。点“我的文件夹”旁的加号可创建文件夹，长按文件夹可修改颜色。',
    if (desktop) '在电脑侧栏点击“我的文件夹”旁的加号可创建文件夹，右键点击文件夹可修改颜色。',
    '文件夹旁的更多菜单支持创建子文件夹、改名和调整顺序。移动后的文案仍可在“全部文案”中搜索。',
    if (mobile) '长按文案选择“多选”，勾选后可批量移动或删除。“全选”只选取当前列表或搜索结果中的文案，批量删除需确认数量。',
    if (desktop) '可将文案拖到目标文件夹，也可在文案的更多菜单中选择移动。',
    '## 删除文案或任务',
    if (mobile) '在手机上长按或左滑文案即可删除。如需恢复，打开“设置 → 文案管理 → 回收站”，找到文案后轻点“恢复”。',
    if (desktop) '在电脑上右键点击列表中的文案即可删除。如需恢复，将回收站中的文件移回原文件夹，再选择“重新读取本地文案”。',
    '删除文案只会将它移至本机回收站，其他设备已保存的副本仍会保留。“待处理”中的任务也可以用相同方式删除。只想从“最近收藏”移除时，请选择“取消收藏”。',
    '## 改变自动归档',
    '打开“设置 → 文案管理 → 按平台自动归档”，分别为不同来源选择目标。选“不自动归档”会把以后的新文案放在文案库根目录，已手动移动的文案不会被移回。',
    '删除文件夹时，笔记和子文件夹会移到上一级，请先检查是否有同名子文件夹。将笔记加入“$_visual”后，原文仍保留在原来的文件夹中。',
  ].join('\n\n');
  final editing = [
    '点击标题或正文即可编辑，停止输入或切换文案时自动保存。',
    if (mac) 'Mac 使用 ⌘Z 撤销编辑。',
    if (windows) 'Windows 使用 Ctrl + Z 撤销编辑。',
  ].join('');
  final recognition = [
    '电脑向作品所在的平台请求公开内容。平台有可用的中文字幕时优先读取字幕，否则使用本地 Whisper 转写。图片中的文字由系统识别。',
    if (mac) 'Apple 芯片 Mac 可使用本地模型整理概要和大纲，按需读取画面。',
    if (windows)
      'Windows 可在“设置 → 本地模型”中下载所需的语音模型和处理组件。中文图片识别异常时，请检查系统的简体中文语言组件。',
  ].join('\n\n');
  final troubleshooting = [
    if (android) ...[
      '## 下拉后找不到快捷按钮',
      '展开快捷设置并进入编辑模式，将“灵感库”拖至常用区域。若已添加但仍未识别，请先复制一段不含链接的普通文字，轻点一次快捷按钮，再回到引导页检查。日后可从“设置 → 下拉快捷收藏”重新添加。',
    ],
    if (iphone) ...[
      '## 快捷指令运行后还需要点完成',
      '请检查“存到灵感库”中是否额外添加了“显示结果”“显示提醒”或“显示通知”。后台收藏只需保留“获取剪贴板”和“灵感库”两个动作。',
    ],
    if (desktop) ...[
      '## 网页快捷键没有反应',
      '在“设置 → 浏览器扩展”中确认已连接，再打开 chrome://extensions/shortcuts 检查快捷键是否与其他扩展冲突。',
    ],
  ].join('\n\n');
  return <String, (String, String)>{
    'welcome': (
      '欢迎使用灵感库',
      '''
灵感库支持收藏抖音、小红书和哔哩哔哩的作品。电脑将收藏内容整理为可编辑和检索的 Markdown 笔记。

## 准备收藏

$welcome

## 编辑示例

打开“使用指南”中的两篇示例，可查看视频文案和图文素材的呈现方式。示例使用虚构内容，修改不会影响其他笔记。

## 重新查看引导

在“设置 → 使用引导”中可以重新查看操作步骤。恢复使用指南只会补回缺少的示例与说明，已有修改会保留。
''',
    ),
    'pair': (
      '连接手机和电脑',
      '''
首次使用手机端时，需要先连接电脑并设置快捷收藏。只在电脑上管理文案时，无需配对。配对会双向同步整个文案库，请仅连接自己的设备。

## 生成配对码

让两台设备接入可相互访问的同一局域网。在电脑端打开“设置 → 设备连接”，点击“生成配对码”。配对码两分钟内有效，请勿转发。

## 在手机上连接

在使用引导的“连接电脑”中点“扫码配对”，允许相机和局域网访问后扫描电脑上的二维码。无法扫码时，可复制电脑上的配对码，在手机上选择“输入配对码”并粘贴。

配对完成后，请按“一键收藏视频和图文”中的说明设置快捷收藏。日后需要手动同步时，请打开手机端“设置 → 连接电脑”，轻点“立即同步”。

## 让电脑接收新内容

$reception

## 更换设备

在电脑上解除旧设备的配对，或在手机上点“忘记这台电脑”，再重新配对。解除配对不会远程删除已经同步的笔记。
''',
    ),
    'capture': ('一键收藏视频和图文', capture),
    'folders': ('使用文件夹与自动归档', folders),
    'edit': (
      '编辑文案和插入图片',
      '''
$editing

## 插入本地图片

选好插入位置，在更多菜单中点“插入图片”，选取照片或图片文件。${desktop ? "电脑也能直接粘贴或拖入，每次一张。" : ""}图片作为文件保存，Markdown 里记录的是相对路径。单张图片请控制在 8 MiB 内。

## 复制与导出

“复制文案”优先复制视频转写或图片识别的正文，不会把概要和个人备注混进去。需要连同来源、标题和备注一起交给其他工具时，选“复制完整 Markdown”。

${desktop ? "电脑端的“显示所在文件夹”可以定位原文件。" : ""}单独复制 Markdown 文本不会附带图片本身，迁移文案库时请连同附件目录一起复制。
''',
    ),
    'visual': (
      '使用$_visual',
      '''
普通视频默认只转写内容并尝试保存封面。需要保留配色、构图或运镜等视觉参考时，可以把笔记拖到“$_visual”，也可以在更多菜单里选择加入。笔记仍留在原来的文件夹，“$_visual”只是额外的标记。

## 它会记录什么

电脑会提取代表性画面，简要记录场景、构图、色彩及画面变化，便于日后检索与创作参考。每篇笔记均保留作品原链接，需要深入分析时，可通过原链接查看完整作品，或交由支持视频读取的 AI 进一步分析。

## 写下想关注的部分

在${_named('remark')}写“我喜欢这个开场的构图”，或者“想看看 00:12 到 00:20 的转场”。应用会识别画面类的备注，在电脑上安排读取。只写普通的选题想法不会要求识别视频画面。

## 结果在哪里

完成后，电脑会把简短的${_named('visual')}写回本篇笔记。它依据抽取的画面，连续动作可能有遗漏。想换一个片段时，先改备注，再从更多菜单重新读取画面。

从“$_visual”移除只取消标记和未完成的读取任务，已写好的文字不会被删掉。画面描述和封面方便今后检索，应用不会永久保存整段原视频。
''',
    ),
    'ai': (
      '让 AI 读取你的素材库',
      '''
如果你使用的 AI 工具支持读取本地文件，可以在电脑的 设置 > 连接我的 AI 中复制连接提示词，提示词里写明了文案库的位置。只想让它读某一篇时，直接把相应的 .md 文件交给它，或者复制完整 Markdown。

## 可以这样提问

请只依据这篇笔记，概括原作者的观点，单独列出我在备注里写下的想法。如果有画面参考，请说明哪些信息来自画面，不要猜测笔记里没记录的动作。

## 注意授权范围

笔记可能包含原始链接、作者信息和个人备注。如果只需转写内容，使用“复制文案”更合适。第三方工具对文件的处理方式取决于它的设置，请按需要选择分享范围。
''',
    ),
    'privacy': (
      '本地模型与隐私说明',
      '''
打开电脑端“设置 → 本地模型”可查看准备情况。已经在电脑上找到的模型无需重复下载。首次准备缺少的模型需要联网并占用磁盘空间，完成后模型在电脑上运行。

## 电脑处理收藏的过程

$recognition

模型在本地运行，不按次收取云端模型调用费用。访问原平台仍需联网，平台可能收到链接和网络地址。

## 文件和备份

文案与图片保存在本地。配对设备之间会同步整个文案库，系统备份也可能包含这些文件。同步不能代替独立备份，重要笔记建议定期另存。
''',
    ),
    'help': (
      '常见问题与解决方法',
      '''
## 手机上显示等待同步

检查电脑是否唤醒并开启接收。在同一 Wi-Fi 下打开手机 App，进入 设置 > 连接电脑 点“立即同步”。如果使用访客网络，设备之间可能无法直接连接。更换电脑后需要重新配对。

## 一直没有转写

在“待处理”查看当前阶段或错误原因。电脑侧检查可用磁盘空间和本地模型。作品需要登录、链接已失效或视频超过当前支持的时长时，可能无法获取。恢复访问后再点“重试”。

## 缺少概要或大纲

打开笔记，点更多菜单里的“重新生成概要和大纲”。它只读取现有正文，不需要重新下载视频或重做语音识别。如果已经手动改过概要，请在确认替换前保留自己需要的文字。

$troubleshooting

## 修改没有出现在另一台设备

先检查当前配对和网络。两端都修改了同一篇时，请检查“冲突备份”，把需要保留的段落合并回原笔记。
''',
    ),
    'video': (
      '示例笔记｜视频文案',
      _note({
        'remark': '下次拍摄时试试从窗边取景。这是一篇示例，可以直接改写。',
        'summary': '这段示范用窗边的自然光拍一杯茶，通过改变杯子和窗户的相对位置来控制反光，让杯口的轮廓更清楚。',
        'outline': '''
1. 正面光会在杯壁上留下明显的反光，影响茶汤的颜色。
2. 把杯子挪到窗户侧面，杯口的亮边就能和背景分开。''',
        'transcript':
            '我刚开始把杯子摆在窗户正前面，拍出来杯壁亮得像一面镜子，里面的茶倒是看不清了。后来把它挪到窗边，顺着侧面那道光拍，杯口就多了一圈亮边，茶的颜色也出来了。',
        'visual': '画面从正面拍摄的玻璃杯切到侧面，深色桌面衬着浅色的杯口，背景里能看见模糊的窗框。',
      }),
    ),
    'gallery': (
      '示例笔记｜图文素材',
      _note({
        'publish_title': '把散落的种子收进纸袋',
        'caption': '换季整理抽屉时，我把不同花期的种子分开放在纸袋里，下次播种就方便多了。',
        'ocr': '''
### 第 1 张

在纸袋正面写下品种和采集月份。

### 第 2 张

把纸袋放进干燥的盒子，盖好后再贴上标签。''',
        'remark': '这篇示例演示图文按图片顺序保存的样子。直接点上面的文字就能纠正识别错误。',
      }),
    ),
  };
}

// Match only the stable factory IDs. Someone's own notes may have the same
// titles, folder name or Markdown fields as the supplied examples.
const guideFolder = '使用指南';
final _guideKeys = <String, String>{
  for (final key in guidePages.keys) Library.guideId('guide-$key'): key,
};

// A 0.4.6 desktop can still send a phone its older, mixed instructions on
// first sync. Only these *exact* shipped bodies qualify for that fallback.
// An edited document always wins, even with the original title and ID.
const _previousGuideBodies = <String, Set<String>>{
  'welcome': {
    'afe6d3953394b3a94250d4452ca4ca8580bf924117642b16670416bf69de3485',
    '57b947848de9202e9edf50d789e02ea7fc69b8ac45308c6c338a56f70a7cc602',
  },
  'capture': {
    '9a6c7491eb5682990968c9167af5901ad7cc85441770925e9a49be8611affa03',
    'f1c39b36e2db3d2ee805c4ccd9567ef2de2e09f0c70684253e69726ca230f157',
    'ae1edb409ccc48aa7c6fe2ea25c2843af6743ab80791d51ff91212ddb54f27e4',
  },
  'pair': {'6211d55f320d8f1c1e52007596463de4cff6cd2300554ec5c35e08dbe45fba82'},
  'folders': {
    'fee61cd8d1dde43e8e0a7b20170f2a0591ed1bd9fba6c9eb4a4f8109bd6a7fae',
  },
  'edit': {'23c5d817818d262664cd73fbf687567d767e5fd3d42542af20eb42ec6dc48af1'},
  'privacy': {
    'e97d895b621b9d2b38ec9d727f9f756d3ca60edfb20f8f5a4cf6d652b088ba95',
  },
  'help': {'8e78add19e43be7359dad90685bfcaec0815ea16030ebda823a8bf8b8ec01ea2'},
};

/// Select the correct guide for reading, searching, editing and copying.
/// Entry.doc keeps the original revision for all optimistic writes.
Document _guideForDisplay(Document d) {
  if (d.folder != guideFolder) return d;
  final key = _guideKeys[d.id];
  if (key == null || d.field('使用指南') != key) return d;
  final (title, standard) = guidePages[key]!;
  final local = _localPages[key]!.$2.trim();
  if (title != d.title || standard.trim() == local) return d;
  final end = d.markdown.indexOf('\n---\n\n', 4);
  if (end == -1 || !d.markdown.endsWith('\n')) return d;
  final start = end + '\n---\n\n'.length;
  if (start >= d.markdown.length) return d;
  final body = d.markdown.substring(start, d.markdown.length - 1);
  if (standard.trim() != body &&
      _previousGuideBodies[key]?.contains(
            sha256.convert(utf8.encode(body)).toString(),
          ) !=
          true) {
    return d;
  }
  return Document(
    d.id,
    title,
    d.folder,
    '${d.markdown.substring(0, start)}$local\n',
    d.path,
    d.modified,
    d.favorite,
  );
}

bool isGuideCopy(Entry item) =>
    item.folder == guideFolder && _guideKeys.containsKey(item.id);

/// Fill gaps only in the view. Never recreate a deleted Markdown file or
/// alter sync/deletion history just because the user opened Help.
Iterable<Entry> guideEntries(List<Entry> items) sync* {
  final copies = {for (final item in items.where(isGuideCopy)) item.id: item};
  for (final page in _guideKeys.entries) {
    final existing = copies[page.key];
    if (existing != null) {
      yield existing;
    } else {
      final (title, body) = _localPages[page.value]!;
      yield Entry.doc(
        Document(
          'builtin-guide-${page.value}',
          title,
          guideFolder,
          body.trim(),
          '',
          DateTime.utc(2000),
          false,
        ),
      );
    }
  }
  yield* items.where((item) => !isGuideCopy(item));
}
