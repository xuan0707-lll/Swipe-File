# 灵感库 iPhone 外部测试准备

本文件是内部草稿。等苹果批准外部测试，并在一台从未登记过的 iPhone 上用公开邀请完整试装后，才将下载入口放到用户确认过的 GitHub 发布页。

## 准备分发

在 Xcode 中选择具有 App Store Connect 权限的开发者计划团队，核对主应用 `com.inspirationinbox.inspirationNext` 和控制中心扩展 `com.inspirationinbox.inspirationNext.Control`。两者必须由同一团队签名。若原标识无法在分发团队注册，先确定新标识并处理老用户数据迁移，保留原机文案和未发出的收藏。

在 App Store Connect 创建应用记录，确认构建号尚未占用。按[本地导出步骤](README.md)生成候选包，核实加密出口合规、隐私声明和实际使用的内容权限。经发布负责人确认后，通过 [Xcode 或 Transporter 上传](https://developer.apple.com/cn/help/app-store-connect/manage-builds/upload-builds/)，等待处理完成。只勾选内部测试的构建无法用于外部测试。

在 [TestFlight 测试信息](https://developer.apple.com/cn/help/app-store-connect/test-a-beta-version/provide-test-information/)填写经确认的反馈邮箱及审核联系人。提交前还要核实电脑端安装包可在一台干净的电脑上运行，提供可访问的电脑端地址和配对演示。不要向审核人员提供开发者的真实文案、设备凭据或临时配对码。

## Beta 版 App 描述草稿

灵感库让你把作品链接、备注和文案保存在自己的设备上。你可以在 iPhone 上整理笔记，或把收藏发到自己的电脑处理。电脑离线时，手机会先保留待处理链接，重新连接后再同步。转写需要配套电脑端，处理结果取决于平台允许访问的内容。

## 本次测试重点

请先在电脑离线时收藏几条你有权使用的作品，重新打开手机应用，检查“待处理”里的链接是否完整。连接电脑后，观察这些收藏是否按顺序进入队列，生成的文案是否回到手机。遇到问题时，请说明设备型号、系统版本和出现问题的操作步骤。发截图前请遮盖私密内容和配对码。

## 审核备注草稿

应用无需注册。首次打开可以跳过使用引导，在“使用指南”里打开“示例笔记｜视频文案”，修改备注后返回并重新打开即可检查本地保存。手机未配对时也可以使用“收藏链接”，在“待处理”里验证离线保存。相机仅在主动扫码配对时需要，用户也可以输入配对码。

要测试跨设备同步，请在自己的电脑上打开配套程序，在“设备连接”中生成配对码。手机连入同一局域网，在“设置 > 连接电脑”中扫码或输入配对码。配对会同步两端的完整文案库，请用干净的测试环境。电脑处理获授权作品的可用字幕或音频，手机端负责接收文案。键入文案、编辑与搜索均可独立在手机上验证。

## 公开邀请的验收

在 TestFlight 创建测试群组，按[苹果外部测试流程](https://developer.apple.com/cn/help/app-store-connect/test-a-beta-version/invite-external-testers/)添加构建并提交审核。确认通过后开启公开邀请，使用真实邀请链接检查以下项目。

- [ ] 未登录 GitHub 的用户可以访问下载页，点 iPhone 入口后可在 TestFlight 接受邀请。测试手机从未加入开发者设备列表，未连接 Xcode，无需打开开发者模式。
- [ ] 从 TestFlight 安装，核对版本和构建号。未配对时保存三条不同的测试链接，退出并重开后能逐一查看。无效输入不得显示保存成功。
- [ ] iOS 18 及以上检查控制中心入口。使用与发布团队一致的 App 重新生成并签名两步快捷指令，确认导入后能在原页面收藏。单独导入快捷指令无法代替安装主应用。
- [ ] 在干净的 Mac 和 Windows 电脑上分别配对，验证离线补传、电脑排队处理、手机取回以及再次同步不重复。用已获授权的实际素材检查真实转写。
- [ ] 从 TestFlight 覆盖更新后已有笔记和未完成任务仍在。记录测试机型、系统、构建号、测试日期与可用期限。邀请停用、满员或构建到期时，及时更新公开页面的状态。

每个 [TestFlight 构建最多测试 90 天](https://developer.apple.com/cn/help/app-store-connect/test-a-beta-version/testflight-overview/)。长期使用需要另行提交正式版，面向中国大陆商店时还要确认 [ICP 备案相关要求](https://developer.apple.com/cn/help/app-store-connect/reference/app-information/app-and-submission-statuses/)。
