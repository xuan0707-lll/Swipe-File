import 'dart:convert';
import 'dart:io';
import 'package:inspiration_core/inspiration_core.dart';

void main() {
  final root = Directory.systemTemp.createTempSync('insp-adv-');
  try {
    final png = <int>[
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
      0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
      0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
      0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89,
      0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41, 0x54,
      0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00, 0x05, 0x00, 0x01,
      0x0D, 0x0A, 0x2D, 0xB4,
      0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
    ];

    // Repro 2: Deep move pushing markdown > 1 MiB leaves DB rule committed and breaks refresh/reopen
    final lib2Dir = Directory('${root.path}/lib2')..createSync();
    final lib2 = Library.open(lib2Dir, desktop: true);
    final imgRef = lib2.storeImage(png, folder: '');
    final unit = '![a]($imgRef)\n';
    final unitBytes = utf8.encode(unit).length;
    final count = (950000 ~/ unitBytes);
    final repeat = unit * count;
    final bigId = lib2.create('超大', repeat, folder: '');
    final big = lib2.get(bigId)!;
    print('REPRO2 note bytes at root: ${utf8.encode(big.markdown).length} (limit 1048576), links: $count');
    final f1 = lib2.createFolder('d1');
    final f2 = lib2.createFolder('d2', parent: f1);
    final f3 = lib2.createFolder('d3', parent: f2);
    final f4 = lib2.createFolder('d4', parent: f3);
    try {
      lib2.moveDocuments([bigId], f4);
      print('REPRO2: move succeeded unexpectedly');
    } catch (e) {
      print('REPRO2 step 1 threw: $e');
      try {
        lib2.refresh();
        print('REPRO2: refresh recovered');
      } catch (e2) {
        print('REPRO2 CONFIRMED: refresh stuck -> $e2');
      }
      lib2.close();
      try {
        final reopened = Library.open(lib2Dir, desktop: true);
        print('REPRO2: reopen recovered');
        reopened.close();
      } catch (e3) {
        print('REPRO2 CONFIRMED: Library.open permanently broken -> $e3');
      }
    }

    // Repro 3: inline editor path depth mismatch
    final lib3Dir = Directory('${root.path}/lib3')..createSync();
    final lib3 = Library.open(lib3Dir, desktop: true);
    final rootId = lib3.create('根笔记', '顶部', folder: '');
    final rootNote = lib3.get(rootId)!;
    final ref = lib3.storeImage(png); // default folder='我的收藏' -> ../附件/
    final edited = lib3.edit(rootId, rootNote.revision, '根笔记', '![图]($ref)\n顶部');
    print('REPRO3 stored ref in editor: $ref');
    print('REPRO3 saved markdown contains ref? ${edited.markdown.contains(ref)}');
    print('REPRO3 CONFIRMED mismatch: ${!edited.markdown.contains(ref)}');
    lib3.close();
  } finally {
    root.deleteSync(recursive: true);
  }
}
