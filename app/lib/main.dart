import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:inspiration_core/inspiration_core.dart';
import 'package:inspiration_core/update.dart';
import 'package:path/path.dart' as p;
import 'controller.dart';
import 'palette.dart';
import 'screens.dart';

/// Desktop library location. INSPIRATION_HOME (non-empty) replaces it,
/// so automated checks can use a throwaway library.
Directory dataDirectory(Map<String, String> environment) {
  final home = environment['INSPIRATION_HOME'] ?? '';
  if (home.isNotEmpty) return Directory(home);
  final support = Platform.isMacOS
      ? p.join(environment['HOME']!, 'Library', 'Application Support')
      : environment['LOCALAPPDATA'] ?? environment['HOME']!;
  return Directory(p.join(support, 'InspirationInboxNext'));
}

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  String? option(String flag) => args
      .where((a) => a.startsWith(flag))
      .map((a) => a.substring(flag.length))
      .firstOrNull;
  final check = option('--startup-check=');
  final ticket = Platform.isWindows ? option('--update-ready=') : null;
  final macTicket = Platform.isMacOS
      ? Platform.environment['SWIPE_MAC_UPDATE']
      : null;
  // Verification only: after the startup check, update from this package and
  // let the restarted app write a second report next to the first.
  final updateFrom = option('--update-from=');
  final updateSha = option('--update-sha256=');
  try {
    final desktop = Platform.isMacOS || Platform.isWindows || Platform.isLinux;
    final root = desktop
        ? dataDirectory(Platform.environment)
        : Directory(
            p.join(
              (await native.invokeMethod<String>('support'))!,
              'InspirationInboxNext',
            ),
          );
    final docs = desktop
        ? null
        : Directory((await native.invokeMethod<String>('documents'))!);
    final lib = Library.open(root, desktop: desktop, documentParent: docs);
    final model = LibraryModel(lib, automaticUpdates: check == null);
    if ((Platform.isWindows && args.contains('--update-rolled-back')) ||
        (Platform.isMacOS &&
            Platform.environment['SWIPE_MAC_ROLLBACK'] == '1')) {
      model.updates.message = '新版未能正常启动，已恢复原版本。请重新下载完整安装包。';
    }
    runApp(InboxApp(model: model));
    if (check != null) {
      final result = await model.startupCheck(File(check));
      // The update path is verified even if an unrelated item failed.
      if (updateFrom != null && updateSha != null) {
        await model.updates.installOffer(
          UpdateOffer(
            version: '0.0.0-check',
            notes: '',
            platform: 'windows',
            download: Uri.parse(updateFrom),
            sha256: updateSha,
            page: Uri.parse('https://github.com/'),
          ),
          relaunch: '--startup-check=$check.after.json',
        );
        // Only reached when the update did not start.
        File(
          '$check.update-error.txt',
        ).writeAsStringSync(model.updates.message);
        exit(1);
      }
      if (result['library']?['ok'] == true && result['worker']?['ok'] == true) {
        await confirmWindowsUpdate(ticket);
      }
      exit(result['ok'] == true ? 0 : 1);
    }
    await model.start();
    await confirmWindowsUpdate(ticket);
    if (macTicket != null) await confirmMacUpdate(macTicket);
  } catch (e) {
    if (check != null) {
      File(check)
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(jsonEncode({'ok': false, 'error': '$e'}));
      exit(1);
    }
    if (ticket != null || macTicket != null) exit(1);
    runApp(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          body: Center(child: SelectableText('未能打开新版文案库，请检查本机存储权限。\n$e')),
        ),
      ),
    );
  }
}

class InboxApp extends StatefulWidget {
  final LibraryModel model;
  const InboxApp({super.key, required this.model});
  @override
  State<InboxApp> createState() => _InboxAppState();
}

class _InboxAppState extends State<InboxApp> {
  final _navigator = GlobalKey<NavigatorState>();
  @override
  Widget build(BuildContext context) {
    const font = String.fromEnvironment('SCREEN_FONT');
    return MaterialApp(
      title: '灵感库',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        fontFamily: font.isEmpty ? null : font,
        scaffoldBackgroundColor: const Color(0xfffbfbfa),
        dialogTheme: const DialogThemeData(
          backgroundColor: Color(0xfffbfbfa),
          surfaceTintColor: Colors.transparent,
        ),
        dividerColor: const Color(0xffe0e2e6),
        dividerTheme: const DividerThemeData(color: Color(0xffe0e2e6)),
        colorScheme: ColorScheme.fromSeed(seedColor: InboxColors.accent)
            .copyWith(
              primary: InboxColors.accentText,
              error: InboxColors.alertText,
              surface: const Color(0xfffbfbfa),
              onSurface: const Color(0xff232429),
            ),
      ),
      navigatorKey: _navigator,
      builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark.copyWith(
          statusBarColor: Colors.transparent,
          systemNavigationBarColor: Colors.transparent,
          systemNavigationBarIconBrightness: Brightness.dark,
          systemNavigationBarContrastEnforced: false,
          systemStatusBarContrastEnforced: false,
        ),
        child: LeadingEdgeBack(
          enabled: () =>
              !widget.model.library.desktop &&
              _navigator.currentState?.canPop() == true,
          back: () => _navigator.currentState?.maybePop(),
          child: child!,
        ),
      ),
      home: widget.model.library.desktop || widget.model.preview
          ? LibraryScreen(model: widget.model)
          : PhoneStartup(
              model: widget.model,
              child: LibraryScreen(model: widget.model),
            ),
    );
  }
}
