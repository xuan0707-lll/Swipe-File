part of '../inspiration_core.dart';

/// A request lives outside the Markdown body. The phone can request work
/// offline, but only a paired desktop can advance a request to completion.
/// A unique token makes a lost acknowledgement harmless and invalidates
/// late results after cancellation or a new, more specific annotation.
extension AnalysisQueue on Library {
  void _openAnalysis() {
    _db.execute('''CREATE TABLE IF NOT EXISTS analysis_queue(
       id TEXT NOT NULL, kind TEXT NOT NULL, token TEXT NOT NULL,
       stamp INTEGER NOT NULL, phase TEXT NOT NULL, error TEXT NOT NULL,
       PRIMARY KEY(id,kind))''');
    // Keep invalid rows for recovery, but don't let a corrupt clock prevent
    // opening the library or send the malformed request to another device.
    _db.execute('''CREATE TEMP VIEW usable_analysis AS
      SELECT * FROM analysis_queue
      WHERE typeof(stamp)='integer' AND stamp BETWEEN 0 AND
        (strftime('%s','now') + 31536000) * 1000000''');
    _clock = _db
        .select('SELECT coalesce(max(stamp),0) AS n FROM usable_analysis')
        .first['n'];
    if (desktop) {
      _db.execute(
          "UPDATE analysis_queue SET phase='queued' WHERE phase='running'");
    }
  }

  Json? _request(String id, String kind) {
    final rows = _db.select(
        'SELECT * FROM usable_analysis WHERE id=? AND kind=?', [id, kind]);
    return rows.isEmpty ? null : Map<String, dynamic>.from(rows.first);
  }

  Json? analysis(String id, String kind) {
    final row = _request(id, kind);
    return row?['phase'] == 'off' ? null : row;
  }

  bool isVisual(String id) => analysis(id, 'visual') != null;
  void unmarkVisual(String id) {
    if (isVisual(id)) _putAnalysis(id, 'visual', _uuid(), _tick(), 'off', '');
  }

  void requestAnalysis(String id, String kind, {bool force = false}) {
    final doc = get(id);
    if (doc == null ||
        doc.folder == '冲突备份' ||
        !const {'visual', 'digest'}.contains(kind)) {
      throw const FormatException('请选择已保存的文案。');
    }
    if (!force &&
        const {'queued', 'running'}.contains(analysis(id, kind)?['phase']))
      return;
    _putAnalysis(id, kind, _uuid(), _tick(), 'queued', '');
  }

  void _putAnalysis(String id, String kind, String token, int stamp,
      String phase, String error) {
    _db.execute('INSERT OR REPLACE INTO analysis_queue VALUES(?,?,?,?,?,?)',
        [id, kind, token, stamp, phase, error]);
    _clock = max(_clock, stamp);
  }

  Json? claimAnalysis() {
    if (!desktop) throw StateError('请在电脑上运行本地分析。');
    final queue = _db.select('''SELECT q.* FROM usable_analysis q
      JOIN pages p ON p.id=q.id AND p.folder!='冲突备份'
      WHERE q.phase='queued' AND NOT EXISTS
      (SELECT 1 FROM usable_analysis a WHERE a.id=q.id AND a.phase='running')
      ORDER BY q.stamp,q.id''');
    for (final row in queue) {
      if (_processingKeys.contains(row['id'])) continue;
      _db.execute("UPDATE analysis_queue SET phase='running' WHERE token=?",
          [row['token']]);
      return Map<String, dynamic>.from(row)..['phase'] = 'running';
    }
    return null;
  }

  void finishAnalysis(Json task, {String error = ''}) {
    if (!desktop) throw StateError('请在电脑上运行本地分析。');
    final message =
        String.fromCharCodes(error.replaceAll('\u0000', '').runes.take(512));
    _db.execute("""UPDATE analysis_queue SET phase=?,error=?
      WHERE id=? AND kind=? AND token=? AND phase='running'""", [
      message.isEmpty ? 'ready' : 'retry',
      message,
      task['id'],
      task['kind'],
      task['token']
    ]);
  }

  List<Json> get _analysisState => _db
      .select("""SELECT q.* FROM usable_analysis q
    JOIN pages p ON p.id=q.id AND p.folder!='冲突备份'""")
      .map((r) => Map<String, dynamic>.from(r))
      .toList();
  bool get _hasRequests =>
      _db.select('SELECT 1 FROM usable_analysis LIMIT 1').isNotEmpty;

  void _mergeRequests(dynamic rows) {
    if (rows is! List) throw const FormatException('整理请求无效。');
    for (final row in rows) {
      if (row is! Json) throw const FormatException('整理请求无效。');
      final id = _requiredString(row, 'id', 64),
          kind = _requiredString(row, 'kind', 6),
          phase = _requiredString(row, 'phase', 7),
          token = _requiredString(row, 'token', 36),
          error = _requiredString(row, 'error', 2048);
      final stamp = row['stamp'];
      if (!_validKey.hasMatch(id) ||
          !_idPattern.hasMatch(token) ||
          !const {'digest', 'visual'}.contains(kind) ||
          !const {'off', 'queued', 'running', 'ready', 'retry'}
              .contains(phase) ||
          stamp is! int ||
          stamp < 0 ||
          stamp > DateTime.now().microsecondsSinceEpoch + 31536000000000) {
        throw const FormatException('整理请求无效。');
      }
      if (desktop && phase != 'queued' && phase != 'off') continue;
      final old = _request(id, kind);
      if (old != null) {
        if (old['token'] == token) {
          if (desktop || old['phase'] == phase && old['error'] == error)
            continue;
        } else if (old['stamp'] > stamp ||
            old['stamp'] == stamp && token.compareTo(old['token']) < 0)
          continue;
      }
      final doc = get(id);
      if (doc == null || doc.folder == '冲突备份') continue;
      // An edit made while the body was still being sent will travel with
      // its matching request on the next pass.
      if (desktop && phase == 'queued' && row['revision'] != doc._syncRevision)
        continue;
      _putAnalysis(id, kind, token, stamp, phase, desktop ? '' : error);
    }
  }

  Future<void> _syncRequests(Exchange exchange) async {
    final rows = <Json>[];
    for (final row in _analysisState) {
      if (row['phase'] != 'queued' && row['phase'] != 'off') continue;
      rows.add({...row, 'revision': get(row['id'])!._syncRevision});
    }
    final response =
        await exchange({'v': 1, 'op': 'analysis', 'requests': rows});
    _mergeRequests(response['requests']);
  }
}
