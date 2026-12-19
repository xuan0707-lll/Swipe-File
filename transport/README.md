# 手机与电脑之间的传输

这是独立的 Dart 库，可由 Flutter 客户端调用。加载时不会开启服务，测试也只在本机回环上运行。库负责把一个 JSON 对象交给宿主的同步处理函数，并将结果加密返回。素材去重、保存、重试和冲突处理由业务层负责。

## 本机验证

在本目录运行以下命令。测试使用系统 `openssl` 临时生成自签名证书，结束时关闭测试服务并清理临时目录。

```sh
dart pub get
dart analyze
dart run test/loopback.dart
```

## 宿主接入示例

以下代码演示同一台设备内的传输，测试端口由系统分配。真机配对时，电脑应显式给出所选局域网网卡的 `bindAddress`，将返回的二维码数据交给显示层，手机扫码后才调用 `pair`。

```dart
import 'dart:io';
import 'package:inbox_transport/inbox_transport.dart';

Future<void> verify(File cert, File key) async {
  final server = await InboxServer.start(
    certificatePem: cert,
    privateKeyPem: key,
    onSync: (request) async => {'echo': request['id']},
  );
  try {
    final qr = server.issuePairingCode();
    final client = await InboxClient.pair(qr);
    final reply = await client.sync({'id': 'temporary'});
    if (reply['echo'] != 'temporary') throw StateError('同步结果不匹配');
    server.revoke(client.deviceId);
  } finally {
    await server.close();
  }
}
```

## 传输约定及边界

- 仅接受明确的本机回环、IPv4 私网或 IPv6 ULA 地址。不会自动扫描设备，也不在通配地址上启动。宿主从 Bonjour 获得新地址后，可调用 `client.at(address, port)` 更新连接位置，保留原证书指纹。
- 电脑使用独立的本地证书和 PEM 私钥。配对数据包含地址、端口、证书的 SHA-256 指纹以及随机的一次性秘密，默认两分钟有效。用户关闭配对页时应调用 `cancelPairing()`。客户端每次传输前都校验指纹与证书有效期。更换证书后需要重新配对。二维码、密钥和令牌均不可写入日志。
- `POST /pair` 接收一次性秘密，最多 512 字节，成功后签发设备 ID 与令牌。`POST /sync` 需要该令牌，单次请求与响应各限 4 MiB。请求须为带明确长度的 UTF-8 JSON 对象。超时默认每个阶段 15 秒。耗时转写应在任务持久化后异步执行。超时不会回滚处理函数，重试请复用同一任务 ID。
- 当前库在内存中维护设备授权，持久化由宿主接入。电脑须在配对及撤销时保存最新的 `server.deviceHashes`，重启时把它传给 `start`。手机仅可把 `client.exportCredential()` 存入系统安全存储，恢复时调用 `InboxClient.restore`。私钥和授权记录都要存放在素材库外。
- 此处不包含扫码界面、凭据管理、Bonjour 广播或后台唤醒，尚需真机实测各系统权限、休眠恢复及跨设备网络可达性。

## Swift 手机端可直接使用的 HTTPS 协议 v1

二维码为 UTF-8 JSON 对象，键为 `v`（整数 1）、`host`（私网数字地址）、`port`（整数 1 至 65535）、`sha256`（叶证书 DER 的 SHA-256，小写十六进制 64 字符）和 `code`（随机 64 个小写十六进制字符）。在用户确认来自自己电脑的二维码后，将证书指纹作为信任起点。检查 TLS 证书有效期和完整指纹后才能发送配对码或凭据，禁止重定向。Bonjour 仅可更新地址及端口，保留原来的证书指纹。证书变更需重新配对。

两个请求都使用 HTTPS POST，指定 `Content-Type: application/json` 和 `Content-Length`，长度按 UTF-8 字节数计算。Swift 的 `URLRequest.httpBody` 可设置为 JSON 编码后的 `Data`，让 URLSession 填写准确的长度。勿采用流式分块上传。

| 路径 | Authorization | 请求体 | 200 响应 |
| --- | --- | --- | --- |
| `/pair` | 不发送此字段 | `{"code":"<二维码中的 code>"}` | `{"id":"<32 位小写十六进制设备编号>","key":"<64 位小写十六进制密钥>"}` |
| `/sync` | `Bearer <id>.<key>` | 业务层定义的 JSON 对象 | 同步处理函数返回的 JSON 对象 |

尖括号只标示占位值。认证头中有一个空格和一个 ASCII 句点，字段名称为 `Authorization`。Swift 可用下面的语句设置头部。

```swift
request.setValue("Bearer \(id).\(key)", forHTTPHeaderField: "Authorization")
```

成功配对后应销毁临时代码，在钥匙串保留 `v`、`host`、`port`、`sha256`、`id` 和 `key` 六项。这个 JSON 对象也可直接交给 Dart 的 `InboxClient.restore`。勿把设备密钥传给发现模块，使用 `client.fingerprint` 读取公开指纹即可。

失败响应通常为 `{"error":数字状态码}`。401 代表同步凭据无效，403 包括无效或过期配对码，408 表示超时，411 表示没有明确的请求长度，413 表示消息过大。遇到 TLS 验证错误应立即停止，不自动使用新证书。未确认接收时保留本地任务，下一次使用相同的任务编号重试。
