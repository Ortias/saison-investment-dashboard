import 'dart:convert';
import 'dart:io';

const fundNames = ['セゾン・グローバルバランスファンド', 'セゾン資産形成の達人ファンド', 'セゾン共創日本ファンド'];
const fundUrls = [
  'https://www.saison-am.co.jp/fund/global/status/past_navs1.csv',
  'https://www.saison-am.co.jp/fund/master/status/past_navs2.csv',
  'https://www.saison-am.co.jp/fund/japan/status/past_navs3.csv',
];
const accountNames = ['特定', 'NISA', '旧NISA', '一般'];
final store = File('saison_data.json');
final http = HttpClient()..connectionTimeout = const Duration(seconds: 15);
Map<String, dynamic> db = {};
final historical = <int, Map<String, double>>{};
DateTime? checkedAt;
String? fetchError;
String day(DateTime d) => '${d.year}/${d.month.toString().padLeft(2, '0')}/${d.day.toString().padLeft(2, '0')}';
List<Map<String, dynamic>> get funds => (db['funds'] as List).cast<Map<String, dynamic>>();
List<Map<String, dynamic>> get holdings => (db['holdings'] as List).cast<Map<String, dynamic>>();
List<Map<String, dynamic>> get snapshots => (db['snapshots'] as List).cast<Map<String, dynamic>>();
List<Map<String, dynamic>> get trades => (db['trades'] as List).cast<Map<String, dynamic>>();
Future<void> save() async {
  final temp = File('${store.path}.tmp');
  final previous = File('${store.path}.previous');
  await temp.writeAsString(const JsonEncoder.withIndent('  ').convert(db), flush: true);
  if (await previous.exists()) await previous.delete();
  final existed = await store.exists();
  if (existed) await store.rename(previous.path);
  try {
    await temp.rename(store.path);
  } catch (_) {
    if (existed && await previous.exists() && !await store.exists()) {
      await previous.rename(store.path);
    }
    rethrow;
  }
  // Keep the previous good JSON as a recovery copy.
}

Future<String> readJsonBody(HttpRequest request) async {
  const limit = 65536;
  if (request.contentLength > limit) throw const FormatException('JSON本文が64KiBを超えています');
  final bytes = <int>[];
  await for (final chunk in request.timeout(const Duration(seconds: 15))) {
    bytes.addAll(chunk);
    if (bytes.length > limit) throw const FormatException('JSON本文が64KiBを超えています');
  }
  return utf8.decode(bytes);
}
Future<void> backupBeforeChange() async {
  if (!await store.exists()) throw StateError('保存データがありません');
  final dir = Directory('saison_backups');
  await dir.create(recursive: true);
  final stamp = DateTime.now().toIso8601String().replaceAll(':', '-');
  final backup = File('${dir.path}/saison_data_$stamp.json');
  await store.copy(backup.path);
  if (await backup.length() == 0) throw StateError('バックアップ失敗');
}


Future<void> refresh({bool force = false}) async {
  if (!force && checkedAt != null && DateTime.now().difference(checkedAt!).inMinutes < 60) return;
  checkedAt = DateTime.now();
  final errors = <String>[];
  for (var i = 0; i < fundNames.length; i++) {
    try {
      final request = await http.getUrl(Uri.parse(fundUrls[i]));
      request.headers.set(HttpHeaders.userAgentHeader, 'Mozilla/5.0 SaisonDashboard/2.0');
      final response = await request.close().timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) throw HttpException('HTTP ${response.statusCode}');
      final bytes = await response.fold<List<int>>(<int>[], (a, b) => a..addAll(b));
      final csv = utf8.decode(bytes, allowMalformed: true).replaceFirst('\uFEFF', '');
      final rows = <String, double>{};
      var latest = '';
      double? price, change;
      for (final line in const LineSplitter().convert(csv)) {
        final parts = line.trim().split(',');
        if (parts.length < 3) continue;
        final match = RegExp(r'^(\d{4})/(\d{1,2})/(\d{1,2})$').firstMatch(parts[0].trim());
        if (match == null) continue;
        final date = DateTime(int.parse(match[1]!), int.parse(match[2]!), int.parse(match[3]!));
        if (date.year != int.parse(match[1]!) || date.month != int.parse(match[2]!) || date.day != int.parse(match[3]!)) continue;
        final p = double.tryParse(parts[1].trim());
        final diff = double.tryParse(parts[2].trim());
        if (p == null || diff == null || !p.isFinite || !diff.isFinite || p <= 0) continue;
        final key = day(date);
        rows[key] = p;
        if (key.compareTo(latest) > 0) { latest = key; price = p; change = diff; }
      }
      if (price == null || change == null || rows.isEmpty) throw const FormatException('有効な基準価額なし');
      historical[i] = rows;
      funds[i]['price'] = price;
      funds[i]['previous'] = price - change;
      funds[i]['date'] = latest;
    } catch (e) { errors.add('${fundNames[i]}: $e'); }
  }
  fetchError = errors.isEmpty ? null : errors.join(' / ');
  db['lastChecked'] = DateTime.now().toIso8601String();
  final base = db['baseline'] as Map;
  if (base['date'] == null && funds.every((f) => f['date'] != null)) {
    // The first known common date is the anchor; transactions start later.
    final ds = funds.map((f) => f['date'] as String).toList()..sort();
    base['date'] = ds.first;
  }
  recordSnapshot();
  await save();
}

void recordSnapshot() {
  if (funds.any((f) => f['price'] == null)) return;
  final dates = funds.map((f) => f['date'] as String).toList();
  if (dates.toSet().length != 1) return; // no mixed valuation dates
  final valuationDate = dates.first;
  final total = holdings.fold<double>(0, (sum, h) => sum + (h['units'] as num).toDouble() * (funds[h['fund'] as int]['price'] as num).toDouble() / 10000);
  final existing = snapshots.indexWhere((s) => s['date'] == valuationDate);
  final row = <String, dynamic>{'date': valuationDate, 'value': total, 'recordedAt': DateTime.now().toIso8601String()};
  if (existing >= 0) { snapshots[existing] = row; } else { snapshots.add(row); }
  snapshots.sort((a, b) => (a['date'] as String).compareTo(b['date'] as String));
}

void initialize() {
  final oldFunds = db['funds'] is List ? db['funds'] as List : [];
  db['funds'] = List.generate(fundNames.length, (i) {
    final old = i < oldFunds.length && oldFunds[i] is Map ? Map<String, dynamic>.from(oldFunds[i]) : <String, dynamic>{};
    return <String, dynamic>{'name': fundNames[i], 'price': null, 'previous': null, 'date': null, ...old, 'name': fundNames[i]};
  });
  if (db['holdings'] is! List) {
    // Migrate the previous one-holding-per-fund format into the 特定 account.
    db['holdings'] = List.generate(8, (i) {
      final f = i ~/ 4;
      final a = i % 4;
      final old = f < oldFunds.length && oldFunds[f] is Map ? oldFunds[f] as Map : {};
      return <String, dynamic>{'fund': f, 'account': accountNames[a], 'units': a == 0 ? (old['units'] ?? 0) : 0,
        'costPer10000': a == 0 ? old['costPer10000'] : null};
    });
  }
  // Add missing fund/account combinations while preserving existing holdings.
  final existing = (db['holdings'] as List).cast<Map<String, dynamic>>();
  for (var f = 0; f < fundNames.length; f++) {
    for (final account in accountNames) {
      if (!existing.any((h) => h['fund'] == f && h['account'] == account)) {
        existing.add({'fund': f, 'account': account, 'units': 0, 'costPer10000': null});
      }
    }
  }
  if (db['snapshots'] is! List) db['snapshots'] = <Map<String, dynamic>>[];
  if (db['trades'] is! List) db['trades'] = <Map<String, dynamic>>[];
  if (db['baseline'] is! Map) {
    // Freeze existing holdings as a starting position, without altering v5 data.
    db['baseline'] = <String, dynamic>{'date': null, 'holdings': [for (final h in holdings) {'fund': h['fund'], 'account': h['account'], 'units': h['units']} ]};
  }

}


// Reconstruct daily holdings from the frozen opening position and recorded trades.
// This is a transaction-based series, not a claim of pre-baseline historical balances.
Map<String, dynamic> ledgerSeries() {
  final base = db['baseline'] as Map;
  final start = base['date'] as String?;
  if (start == null) return {'points': <Map<String, dynamic>>[], 'cashFlow': 0.0, 'marketChange': 0.0};
  final positions = <String, int>{};
  for (final h in base['holdings'] as List) {
    positions['${h['fund']}|${h['account']}'] = (h['units'] as num).toInt();
  }
  // For accounts without trades, the currently registered position is the
  // authoritative opening position. This also corrects older baseline records
  // created before account-scoped editing was introduced.
  for (final h in holdings) {
    final fi = h['fund'];
    final ac = h['account'];
    if (!trades.any((t) => t['fund'] == fi && t['account'] == ac)) {
      positions['$fi|$ac'] = (h['units'] as num).toInt();
    }
  }
  final ordered = trades.toList()..sort((a, b) {
    final byDate = (a['date'] as String).compareTo(b['date'] as String);
    return byDate != 0 ? byDate : (a['id'] as int).compareTo(b['id'] as int);
  });
  final common = <String>{};
  for (final map in historical.values) { common.addAll(map.keys); }
  final dates = common.where((d) => d.compareTo(start) >= 0).toList()..sort();
  final points = <Map<String, dynamic>>[];
  var cursor = 0;
  var netFlow = 0.0;
  double? opening;
  for (final date in dates) {
    while (cursor < ordered.length && (ordered[cursor]['date'] as String).compareTo(date) <= 0) {
      final t = ordered[cursor++];
      final key = '${t['fund']}|${t['account']}';
      final sign = t['type'] == '購入' ? 1 : -1;
      positions[key] = (positions[key] ?? 0) + sign * (t['units'] as num).toInt();
      netFlow += sign * (t['amount'] as num).toDouble();
    }
    var valid = true;
    var value = 0.0;
    for (final entry in positions.entries) {
      if (entry.value == 0) continue;
      final fund = int.parse(entry.key.split('|').first);
      final map = historical[fund];
      if (map == null || map.isEmpty) { valid = false; break; }
      final keys = map.keys.toList()..sort();
      if (date.compareTo(keys.first) < 0) continue;
      final price = map[date];
      if (price == null) { valid = false; break; }
      value += price * entry.value / 10000;
    }
    if (valid) {
      opening ??= value - netFlow;
      points.add({'date': date, 'value': value, 'cashFlow': netFlow, 'marketChange': value - opening - netFlow});
    }
  }
  final last = points.isEmpty ? null : points.last;
  return {'points': points, 'cashFlow': last?['cashFlow'] ?? 0.0, 'marketChange': last?['marketChange'] ?? 0.0};
}

Map<String, dynamic> publicState() {
  // Historical series A: current holdings projected back at historical NAVs.
  final units = List.generate(fundNames.length, (i) => holdings.where((h) => h['fund'] == i).fold<int>(0, (sum, h) => sum + (h['units'] as num).toInt()));
  // Use the union of dates; zero-unit funds do not limit the range.
  final active = [for (var i = 0; i < fundNames.length; i++) if (units[i] > 0) i];
  final allDates = <String>{};
  if (active.isEmpty) {
    for (final map in historical.values) { allDates.addAll(map.keys); }
  } else {
    for (final i in active) { allDates.addAll(historical[i]?.keys ?? <String>[]); }
  }
  final sorted = allDates.toList()..sort();
  final projection = <Map<String, dynamic>>[];
  final firstDates = <int, String>{};
  for (final i in active) {
    final map = historical[i];
    if (map != null && map.isNotEmpty) {
      final keys = map.keys.toList()..sort();
      firstDates[i] = keys.first;
    }
  }
  for (final d in sorted) {
    double total = 0;
    var valid = true;
    for (final i in active) {
      final map = historical[i];
      if (map == null || map.isEmpty) { valid = false; break; }
      if (d.compareTo(firstDates[i]!) < 0) continue; // before fund inception
      final price = map[d];
      if (price == null) { valid = false; break; } // never invent missing NAV
      total += price * units[i] / 10000;
    }
    if (valid) projection.add({'date': d, 'value': total});
  }
  return {...db, 'projection': projection, 'ledger': ledgerSeries(), 'error': fetchError};
}

Future<void> main() async {
  if (await store.exists()) {
    try { db = Map<String, dynamic>.from(jsonDecode(await store.readAsString())); } catch (e) { stderr.writeln('保存データを読めません。元ファイルを保護するため起動を停止します: $e'); rethrow; }
  }
  initialize();
  await refresh(force: true);
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 8081);
  print('Saison API running on http://127.0.0.1:8081');
  await for (final request in server) {
    final response = request.response;
    response.headers.set('Access-Control-Allow-Origin', 'http://localhost:8080');
    response.headers.set('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
    response.headers.set('Access-Control-Allow-Headers', 'Content-Type');
    response.headers.contentType = ContentType.json;
    try {
      final origin = request.headers.value('origin');
      final host = request.headers.value('host');
      final allowedHost = host == '127.0.0.1:8081' || host == 'localhost:8081';
      // Browser requests must originate from the local Flutter page.
      // Missing Origin is rejected, including for non-browser clients.
      if (!allowedHost || origin != 'http://localhost:8080') {
        response.statusCode = HttpStatus.forbidden;
        response.write(jsonEncode({'error':'許可されていないアクセスです'}));
      } else if (request.method == 'POST' && request.uri.path != '/api/shutdown' && request.uri.path != '/api/refresh' &&
          request.headers.contentType?.mimeType != 'application/json') {
        response.statusCode = HttpStatus.unsupportedMediaType;
        response.write(jsonEncode({'error':'JSON形式で送信してください'}));
      } else if (request.method == 'OPTIONS') { response.statusCode = 204; }
      else if (request.uri.path == '/api/shutdown' && request.method == 'POST') {
        final origin = request.headers.value('origin');
        if (origin != 'http://localhost:8080') {
          response.statusCode = 403;
          response.write(jsonEncode({'error': '許可されていないアクセスです'}));
        } else {
          await save();
          await File('.saison_shutdown_requested').writeAsString(DateTime.now().toIso8601String());
          response.write(jsonEncode({'ok': true}));
        }
      }
      else if (request.uri.path == '/api/state' && request.method == 'GET') {
        await refresh();
        response.write(jsonEncode(publicState()));
      } else if (request.uri.path == '/api/refresh' && request.method == 'POST') {
        await refresh(force: true);
        response.write(jsonEncode(publicState()));
        } else if (request.uri.path == '/api/baseline/date' && request.method == 'POST') {
          final body = jsonDecode(await readJsonBody(request)) as Map<String, dynamic>;
          final proposed = body['date'];
          if (trades.isNotEmpty) {
            response.statusCode = 409;
            response.write(jsonEncode({'error':'取引履歴があるため記録開始日を変更できません'}));
          } else if (proposed is! String ||
              !RegExp(r'^\d{4}/\d{2}/\d{2}$').hasMatch(proposed) ||
              historical.length != fundNames.length ||
              !historical.values.every((navs) => navs.containsKey(proposed))) {
            response.statusCode = 422;
            response.write(jsonEncode({'error':'指定日は3銘柄共通のCSV基準価額がありません。営業日を選んでください'}));
          } else {
            await backupBeforeChange();
            (db['baseline'] as Map)['date'] = proposed;
            // Keep opening positions aligned with manually registered holdings.
            (db['baseline'] as Map)['holdings'] = [
              for (final h in holdings) {'fund':h['fund'], 'account':h['account'], 'units':h['units']}
            ];
            await save();
            response.write(jsonEncode({'ok':true, 'date':proposed}));
          }
      } else if (request.uri.path == '/api/holdings' && request.method == 'POST') {
        final body = jsonDecode(await readJsonBody(request)) as Map<String, dynamic>;
        final fi = body['fund'], account = body['account'], units = body['units'];
        final mode = body['mode'], cost = body['costPer10000'], gain = body['gain'], date = body['date'], reference = body['referenceValue'];
        if (fi is int && fi >= 0 && fi < fundNames.length && accountNames.contains(account) &&
            trades.any((t) => t['fund'] == fi && t['account'] == account)) {
          response.statusCode = 409;
          response.write(jsonEncode({'error': 'この銘柄・口座区分には取引履歴があります。保有設定は直接変更できません。'}));
        } else if (fi is! int || fi < 0 || fi >= fundNames.length || !accountNames.contains(account) || units is! int || units < 0 || units > 1000000000000 ||
            (mode != 'gain' && mode != 'direct') ||
            (mode == 'direct' && cost != null && (cost is! num || !cost.isFinite || cost < 0 || cost > 1e15)) ||
            (mode == 'gain' && (gain is! num || !gain.isFinite || units == 0 || date is! String || !RegExp(r'^\d{4}/\d{2}/\d{2}$').hasMatch(date))) ||
            (reference != null && (reference is! num || !reference.isFinite || reference < 0))) {
          response.statusCode = 400;
          response.write(jsonEncode({'error': '入力値が不正です'}));
        } else {
          double? calculated = (cost as num?)?.toDouble();
          String? warning;
          if (mode == 'gain') {
            final p = historical[fi]?[date];
            if (p == null) {
              response.statusCode = 422;
              response.write(jsonEncode({'error': '指定日のCSV価格がありません。営業日を確認してください。'}));
            } else {
              final value = p * units / 10000;
              final basis = value - (gain as num).toDouble();
              if (basis < 0) {
                response.statusCode = 422;
                response.write(jsonEncode({'error': '逆算した取得金額がマイナスです。口数・損益額・日付を確認してください。'}));
              } else {
                calculated = basis * 10000 / units;
                if (reference is num && (value - reference).abs() > 2) warning = 'マイページ評価額とCSV計算額に差があります：${value.round()}円 / ${reference.round()}円';
              }
            }
          }
          if (response.statusCode == HttpStatus.ok) {
            final index = holdings.indexWhere((h) => h['fund'] == fi && h['account'] == account);
            final row = <String, dynamic>{'fund': fi, 'account': account, 'units': units, 'costPer10000': calculated};
            // No transactions for this fund/account: keep the frozen opening position in sync.
            // Back up the entire JSON before modifying either holdings or baseline.
            final base = db['baseline'] as Map;
            final baseHoldings = base['holdings'] as List;
            final baseIndex = baseHoldings.indexWhere((b) => b['fund'] == fi && b['account'] == account);
            await backupBeforeChange();
            if (index >= 0) { holdings[index] = row; } else { holdings.add(row); }
            if (baseIndex >= 0) {
              (baseHoldings[baseIndex] as Map)['units'] = units;
            } else {
              baseHoldings.add({'fund': fi, 'account': account, 'units': units});
            }
            recordSnapshot();
            await save();
            response.write(jsonEncode({'ok': true, 'costPer10000': calculated, 'warning': warning}));
          }
        }
      } else if (request.uri.path == '/api/holding/remove' && request.method == 'POST') {
        final body = jsonDecode(await readJsonBody(request)) as Map<String, dynamic>;
        final fi = body['fund']; final ac = body['account'];
        if (fi is! int || fi < 0 || fi >= fundNames.length || !accountNames.contains(ac)) {
          response.statusCode = 400; response.write(jsonEncode({'error':'対象が不正です'}));
        } else if (trades.any((t) => t['fund'] == fi && t['account'] == ac)) {
          response.statusCode = 409; response.write(jsonEncode({'error':'この口座には取引履歴があるため解除できません'}));
        } else {
          final h = holdings.firstWhere((h) => h['fund'] == fi && h['account'] == ac);
          if ((h['units'] as num) == 0 && h['costPer10000'] == null) {
            response.statusCode = 409;
            response.write(jsonEncode({'error':'この口座には解除する保有設定がありません'}));
          } else {
          await backupBeforeChange();
          h['units'] = 0; h['costPer10000'] = null;
          final base = db['baseline'] as Map;
          for (final b in (base['holdings'] as List)) {
            if (b['fund'] == fi && b['account'] == ac) b['units'] = 0;
          }
          recordSnapshot(); await save();
          response.write(jsonEncode({'ok':true}));
          }
        }
      } else if (request.uri.path == '/api/trade/cancel' && request.method == 'POST') {
        final body = jsonDecode(await readJsonBody(request)) as Map<String, dynamic>;
        final id = body['id'];
        final idx = trades.indexWhere((t) => t['id'] == id);
        if (idx < 0) { response.statusCode = 404; response.write(jsonEncode({'error':'取引が見つかりません'})); }
        else {
          final t = trades[idx];
          final later = trades.skip(idx + 1).any((x) => x['fund'] == t['fund'] && x['account'] == t['account']);
          final before = t['beforeUnits'];
          final cost = t['beforeCostPer10000'];
          final h = holdings.firstWhere((h) => h['fund'] == t['fund'] && h['account'] == t['account']);
          final expected = (before is int && t['units'] is num) ? before + (t['type'] == '購入' ? (t['units'] as num).toInt() : -(t['units'] as num).toInt()) : -1;
          final currentCost = (h['costPer10000'] as num?)?.toDouble();
          final priorCost = (cost as num?)?.toDouble();
          final amount = (t['amount'] as num?)?.toDouble();
          double? expectedCost;
          if (before is int && before >= 0 && amount != null && amount.isFinite &&
              t['units'] is num && expected >= 0 && expected <= 1000000000000) {
            if (t['type'] == '購入') {
              expectedCost = priorCost == null && before > 0 ? null :
                ((priorCost ?? 0) * before / 10000 + amount) * 10000 / expected;
            } else if (t['type'] == '売却') {
              expectedCost = expected == 0 ? null : priorCost;
            }
          }
          final costMatches = expectedCost == null ? currentCost == null :
              currentCost != null && (expectedCost - currentCost).abs() <= 0.01;
          if (later || before is! int || before < 0 ||
              !t.containsKey('beforeCostPer10000') || (cost != null && cost is! num) ||
              expected < 0 || expected > 1000000000000 ||
              h['units'] != expected || !costMatches) {
            response.statusCode = 409;
            response.write(jsonEncode({'error':'取消できません。後続取引、復元情報の不足、または現在残高との不一致があります。'}));
          } else {
            await backupBeforeChange();
            h['units'] = before; h['costPer10000'] = cost;
            trades.removeAt(idx);
            recordSnapshot(); await save();
            response.write(jsonEncode({'ok':true}));
          }
        }
      } else if (request.uri.path == '/api/trades' && request.method == 'POST') {
        final body = jsonDecode(await readJsonBody(request)) as Map<String, dynamic>;
        final fi = body['fund'], account = body['account'], type = body['type'];
        final inputUnits = body['units'], inputAmount = body['amount'], date = body['date'];
        final all = body['all'] == true;
        final baseDate = (db['baseline'] as Map)['date'] as String?;
        if (fi is! int || fi < 0 || fi >= fundNames.length || !accountNames.contains(account) ||
            (type != '購入' && type != '売却') || (inputUnits != null && (inputUnits is! int || inputUnits <= 0 || inputUnits > 1000000000000)) ||
            (inputAmount != null && (inputAmount is! num || !inputAmount.isFinite || inputAmount <= 0 || inputAmount > 1e15)) ||
            (inputUnits == null && inputAmount == null && !all) || (all && type != '売却') ||
            date is! String || !RegExp(r'^\d{4}/\d{2}/\d{2}$').hasMatch(date) ||
            baseDate == null || date.compareTo(baseDate) <= 0 ||
            (funds[fi]['date'] is String && date.compareTo(funds[fi]['date'] as String) > 0)) {
          response.statusCode = 422;
          response.write(jsonEncode({'error': '日付・口数・金額を確認してください。取引日は記録開始日の翌営業日以降、最新CSV基準日以前です。'}));
          } else if (historical[fi]?[date] == null) {
            response.statusCode = 422;
            response.write(jsonEncode({'error': '$dateは基準価額がありません。営業日を指定してください。'}));
        } else {
          final index = holdings.indexWhere((h) => h['fund'] == fi && h['account'] == account);
          final h = holdings[index];
          final currentUnits = (h['units'] as num).toInt();
          final nav = (historical[fi]![date] as double);
          final units = all ? currentUnits : inputUnits is int ? inputUnits : ((inputAmount as num).toDouble() * 10000 / nav).round();
          final amount = all ? nav * units / 10000 : inputAmount is num ? inputAmount.toDouble() : nav * units / 10000;
          if (type == '売却' && currentUnits <= 0) {
            response.statusCode = 422;
            response.write(jsonEncode({'error': 'この銘柄・口座区分には保有口数がありません。売却できません。'}));
          } else if (units <= 0 || units > 1000000000000) {
            response.statusCode = 422;
            response.write(jsonEncode({'error': '取引口数が0口または範囲外です。金額を確認してください。'}));
          } else if (type == '売却' && units > currentUnits) {
            response.statusCode = 422;
            response.write(jsonEncode({'error': '売却口数が保有口数を超えています。'}));
          } else if (trades.isNotEmpty && date.compareTo(trades.map((t) => t['date'] as String).reduce((a, b) => a.compareTo(b) > 0 ? a : b)) < 0) {
            response.statusCode = 422;
            response.write(jsonEncode({'error': '取引は日付順に登録してください。過去の取引を追加する場合は再計算機能が必要です。'}));
          } else {
            final oldCost = (h['costPer10000'] as num?)?.toDouble();
            final newUnits = type == '購入' ? currentUnits + units : currentUnits - units;
            double? newCost;
            if (type == '購入') {
              newCost = oldCost == null && currentUnits > 0 ? null : ((oldCost ?? 0) * currentUnits / 10000 + amount.toDouble()) * 10000 / newUnits;
            } else {
              newCost = newUnits == 0 ? null : oldCost;
            }
            await backupBeforeChange();
            h['units'] = newUnits;
            h['costPer10000'] = newCost;
            final id = DateTime.now().microsecondsSinceEpoch;
            trades.add({'id': id, 'date': date, 'fund': fi, 'account': account, 'type': type, 'units': units, 'amount': amount, 'beforeUnits': currentUnits, 'beforeCostPer10000': oldCost});
            recordSnapshot();
            await save();
            response.write(jsonEncode({'ok': true, 'units': units, 'amount': amount, 'estimated': inputUnits == null || inputAmount == null}));
          }
        }
      } else { response.statusCode = 404; response.write('{}'); }
    } catch (e) { response.statusCode = 500; response.write(jsonEncode({'error': '$e'})); }
    await response.close();
  }
}
