/// Headless core used by all four app targets. No side effects on import.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

export 'package:inbox_transport/inbox_transport.dart';

part 'src/capture.dart';
part 'src/library.dart';
part 'src/trash.dart';
part 'src/folders.dart';
part 'src/analysis.dart';
part 'src/images.dart';
part 'src/image_sync.dart';
part 'src/sync.dart';
part 'src/worker.dart';
part 'src/note_format.dart';
part 'src/note_format_source.dart';
