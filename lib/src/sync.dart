part of '../inspiration_core.dart';

typedef Exchange = Future<Json> Function(Json data);
final _validKey = RegExp('^[0-9a-f]{64}\$');

String _conflictTitle(String title) {
  const suffix = '（本机冲突）';
  var remaining = 1024 - utf8.encode(suffix).length;
  final prefix = StringBuffer();
  for (final rune in title.runes) {
    remaining -= utf8.encode(String.fromCharCode(rune)).length;
    if (remaining < 0) break;
    prefix.writeCharCode(rune);
  }
  return '$prefix$suffix';
}

extension Sync on Library {
  void _base(String id, String value) =>
      _db.execute('INSERT OR REPLACE INTO bases VALUES(?,?)', [id, value]);
  String? _known(String id) {
    final rows = _db.select('SELECT revision FROM bases WHERE id=?', [id]);
    return rows.isEmpty ? null : rows.first['revision'];
  }

  Json _data(Document d, {required bool folders}) => {
        'text': d._syncText,
        'title': d.title,
        'folder': folders || _legacy.contains(d.folder) ? d.folder : '我的收藏',
      };
  Document _adopt(String id, Json input, Document? old) {
    final text = _requiredString(input, 'text', _maxMd),
        title = _requiredString(input, 'title', 1024),
        folder = _requiredString(input, 'folder', 768);
    // The paired peer may name a declared folder, never an arbitrary path.
    if (!_isFolder(folder, local: true) ||
        folder == '冲突备份' ||
        _header(text, '灵感编号') != id ||
        _header(text, '标题') != title) throw const FormatException('文案版本不匹配。');
    final legacyFolder =
        const {'视频文案', '图文素材'}.contains(folder) && !_isFolder(folder);
    final destination =
        legacyFolder ? destinationFor(_header(text, '平台') ?? '') : folder;
    return _store(id, title, _placement(id, destination), text, old?.revision);
  }

  /// The desktop never accepts a remote filesystem path or deletion.
  Future<Json> serve(Json request) async {
    if (!desktop || request['v'] != 1) throw const FormatException('协议版本不匹配。');
    switch (request['op']) {
      case 'status':
        // A notification may outlive the inbox file. Never enqueue, re-send
        // its contents, or reset backoff while refreshing that notification.
        final id = _requiredString(request, 'id', 64);
        final row = _job(id);
        if (row == null || row['phase'] == 'discarded') {
          return {'id': id, 'discarded': true};
        }
        return {
          'id': id,
          'phase': row['phase'],
          if (row['phase'] == 'retry' &&
              row['tries'] is int &&
              row['tries'] >= 5)
            'exhausted': true,
        };
      case 'submit':
        final c = Capture.fromJson(request['entry'] as Json);
        enqueue(c);
        final job = _job(c.id)!;
        if (job['phase'] == 'discarded') {
          // Older native clients only know queued/ready/retry.
          return {
            'id': c.id,
            'phase': 'retry',
            'exhausted': true,
            'error': '电脑端已删除该任务。',
            'discarded': true
          };
        }
        if (request['retry'] == true) {
          // A lost acknowledgement may arrive after the worker has failed
          // again. Never reset its backoff twice for the same tap.
          final seq = request['retrySeq'];
          final key = 'retry.ack.${c.id}';
          if (seq == null) {
            if (job['phase'] == 'retry') retry(c.id); // Older phones.
          } else if (seq is! int || seq <= 0) {
            throw const FormatException('重试编号无效。');
          } else if (seq > (int.tryParse(setting(key) ?? '') ?? 0)) {
            _db.execute('BEGIN IMMEDIATE');
            try {
              if (job['phase'] == 'retry') retry(c.id);
              setSetting(key, seq.toString());
              _db.execute('COMMIT');
            } catch (_) {
              _db.execute('ROLLBACK');
              rethrow;
            }
          }
        }
        final row = _job(c.id)!;
        return {
          'id': c.id,
          'phase': row['phase'],
          'error': row['error'],
          if (row['phase'] == 'retry' &&
              row['tries'] is int &&
              row['tries'] >= 5)
            'exhausted': true
        };
      case 'list':
        refresh();
        final folders = request['catalog'] is Json;
        final colors = request['folderColors'] is Json;
        if (folders) _mergeRules(request['catalog'], request['folderColors']);
        final all = search().where((d) => d.folder != '冲突备份');
        return {
          'pages': {for (final d in all) d.id: d._syncRevision},
          if (folders) ...{'catalog': _rules, 'requests': _hasRequests},
          if (folders && colors) 'folderColors': _colorRules,
          if (request['images'] == 1) ...{
            'images': 1,
            'missingImages': _missingImages(all),
          }
        };
      case 'analysis':
        _mergeRequests(request['requests']);
        return {'requests': _analysisState};
      case 'image':
        return _serveImage(request);
      case 'page':
        final id = _requiredString(request, 'id', 64);
        if (!_validKey.hasMatch(id)) throw const FormatException();
        final current = get(id);
        if (current?.folder == '冲突备份' || current == null && _discarded(id)) {
          return {'missing': true};
        }
        if (request['write'] != null &&
            request['base'] == current?._syncRevision) {
          final saved = _adopt(id, request['write'] as Json, current);
          return {
            'revision': saved._syncRevision,
            if (request['images'] == 1)
              'missingImages': _missingImages([saved]),
          };
        }
        if (current == null) return {'missing': true};
        return {
          'read': _data(current, folders: request['folders'] == 1),
          'revision': current._syncRevision
        };
      default:
        throw const FormatException('未知操作。');
    }
  }

  /// Transmit pending captures first. Compare revisions, fetching only changed
  /// Markdown files. A lost reply is safe: repeat uses the same UUID + digest.
  Future<({int sent, int pulled, int conflicts})> sync(Exchange exchange,
      {void Function()? onDocuments}) async {
    if (desktop) throw StateError('由手机发起同步。');
    int sent = 0, pulled = 0, conflicts = 0;
    // The UI lists newest first, but a backlog is submitted oldest first.
    for (final row in pending.reversed) {
      if (phase(row['id']) == 'discarded') continue;
      final retrying = row['phase'] == 'local' && row['tries'] > 0;
      final reply = await exchange({
        'op': 'submit',
        'v': 1,
        'entry': jsonDecode(row['payload']),
        'retry': retrying,
        if (retrying) 'retrySeq': row['tries'],
      });
      // The user might have requested a retry or deleted this job while
      // an earlier status poll was in flight.
      if (phase(row['id']) != row['phase']) continue;
      if (reply['id'] != row['id'] ||
          !['queued', 'ready', 'retry'].contains(reply['phase']))
        throw const FormatException('电脑未确认接收。');
      if (reply['discarded'] == true) {
        // A terminal job receipt. Never remove a local file on peer request.
        _db.execute(
            "UPDATE jobs SET phase='discarded' WHERE id=?", [row['id']]);
        continue;
      }
      if (row['phase'] == 'local') sent++;
      // ready is recorded only after the actual document has landed.
      final working = reply['phase'] == 'queued' && reply['progress'] is String;
      _db.execute(
          'UPDATE jobs SET phase=?,error=?,next=?,tries=tries+1 WHERE id=?', [
        working
            ? 'processing'
            : reply['phase'] == 'ready'
                ? 'receiving'
                : reply['phase'],
        working
            ? _requiredString(reply, 'progress', 128)
            : reply['error'] ?? '',
        reply['exhausted'] == true ? -1 : 0,
        row['id']
      ]);
    }
    // Old v1 peers ignore this optional capability and still exchange text.
    // Reconcile missing images even if neither document revision changed
    // (upgrade, dropped connection, lost acknowledgement or missing file).
    refresh();
    final listing = await exchange({
      'v': 1,
      'op': 'list',
      'images': 1,
      'catalog': _rules,
      'folderColors': _colorRules,
    });
    final folders = listing['catalog'] is Json;
    if (folders) _mergeRules(listing['catalog'], listing['folderColors']);
    final pages = listing['pages'] as Json;
    final images = listing['images'] == 1;
    final references = <String, String>{};
    final remoteMissing = <String>{};
    final confirmed = <String>{};
    void remember(Document d) {
      confirmed.add(d.id);
      if (images) {
        for (final name in _imageNames(d.markdown)) {
          references[name] = d.id;
        }
      }
    }

    void missing(Json packet) {
      final names = packet['missingImages'];
      if (names is List) remoteMissing.addAll(names.whereType<String>());
    }

    missing(listing);
    final local = {
      for (final d in search())
        if (d.folder != '冲突备份') d.id: d
    };
    for (final id in {...pages.keys, ...local.keys}) {
      if (!_validKey.hasMatch(id)) throw const FormatException();
      // A user may have edited a later item while waiting on the network.
      final old = get(id);
      if (old?.folder == '冲突备份' || old == null && _discarded(id)) continue;
      final base =
          _known(id) ?? (pages[id] == null ? null : setting('guide.base.$id'));
      final revision = old?._syncRevision;
      if (pages[id] == revision && revision != null) {
        _base(id, revision);
        remember(old!);
        continue;
      }
      if (pages[id] == null && base != null)
        continue; // Never propagate an implicit deletion.
      final write = old != null && revision != base;
      final response = await exchange({
        'v': 1,
        'op': 'page',
        'id': id,
        'base': base,
        if (images && write) 'images': 1,
        if (folders) 'folders': 1,
        if (write) 'write': _data(old, folders: folders)
      });
      if (response['missing'] == true) continue;
      if (response.containsKey('read')) {
        if (get(id)?._syncRevision != revision || _discarded(id)) continue;
        if (write) {
          create(_conflictTitle(old.title), old.markdown, folder: '冲突备份');
          conflicts++;
        }
        final next = _adopt(id, response['read'] as Json, get(id));
        _base(id, next._syncRevision);
        remember(next);
        pulled++;
      } else if (write &&
          revision != null &&
          revision == response['revision']) {
        _base(id, revision);
        remember(old);
        missing(response);
      } else {
        throw const FormatException('保存结果未确认。');
      }
    }
    // Resolve the body first so a request always uses its own annotation.
    if (folders && (listing['requests'] == true || _hasRequests)) {
      await _syncRequests(exchange);
    }
    if (images)
      await _syncImages(exchange, references, remoteMissing, onDocuments);
    // A ready receipt without a confirmed body (e.g. an interrupted page
    // transfer) must never make the original disappear from the native queue.
    for (final row
        in _db.select("SELECT id,doc FROM jobs WHERE phase='receiving'")) {
      if (confirmed.contains(row['doc'])) {
        _db.execute(
            "UPDATE jobs SET phase='ready' WHERE id=? AND phase='receiving' AND doc IN (SELECT id FROM pages)",
            [row['id']]);
      }
    }
    archiveCompletedInbox();
    return (sent: sent, pulled: pulled, conflicts: conflicts);
  }
}
