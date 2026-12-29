import 'dart:convert';
import 'dart:html' as html;
import 'dart:math' as math;
import 'package:flutter/material.dart';

const names = ['セゾン・グローバルバランスファンド', 'セゾン資産形成の達人ファンド', 'セゾン共創日本ファンド'];
const accounts = ['特定', 'NISA', '旧NISA', '一般'];
const navy = Color(0xff17283e);
const blue = Color(0xff2877bc);
const teal = Color(0xff078263);
const chartColors = [Color(0xff1167d8), Color(0xff65b9f4), Color(0xff16a3a0), Color(0xff9775d5)];

String digits(num n) => n.abs().round().toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
String yen(num n) => '${n < 0 ? '-' : ''}${digits(n)}円';
String signed(num n) => '${n >= 0 ? '+' : ''}${yen(n)}';

class Holding {
  Holding(this.fund, this.account, this.units, this.cost);
  final int fund;
  final String account;
  int units;
  double? cost;
  double value(double? price) => units * (price ?? 0) / 10000;
  double? profit(double? price) => cost == null || price == null ? null : value(price) - cost! * units / 10000;
}

class Point {
  Point(this.date, this.value);
  final String date;
  final double value;
}

void main() => runApp(MaterialApp(
  title: 'セゾン投信 資産ダッシュボード', debugShowCheckedModeBanner: false,
  theme: ThemeData(useMaterial3: true, scaffoldBackgroundColor: const Color(0xfff5f7fb), colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff194e86))),
  home: const Dashboard(),
));

class Dashboard extends StatefulWidget {
  const Dashboard({super.key});
  @override
  State<Dashboard> createState() => _DashboardState();
}

class _DashboardState extends State<Dashboard> {
  static const api = 'http://127.0.0.1:8081';
  final holdings = <Holding>[];
  final prices = <double?>[null, null, null];
  final previous = <double?>[null, null, null];
  final dates = <String?>[null, null, null];
  List<Point> projection = [], snapshots = [], ledgerPoints = [];
  List<Map<String, dynamic>> trades = [];
  String? baselineDate;
  final baselineDateCtl = TextEditingController();
  String? baselineError;
  double netFlow = 0, marketChange = 0;
  int tradeFund = 0, tradeAccount = 0, tradeType = 0;
  final tradeDateCtl = TextEditingController(), tradeUnitsCtl = TextEditingController(), tradeAmountCtl = TextEditingController();
  String? tradeError;
  bool sellAll = false;
  String status = 'データ取得中…';
  int page = 0, fund = 0, account = 0, mode = 0, chartMode = 0, pieMode = 0;
  String period = '1年';
  bool loading = false, saving = false;
  String? error;
  final unitsCtl = TextEditingController(), amountCtl = TextEditingController(), dateCtl = TextEditingController(), referenceCtl = TextEditingController();
  Holding holding(int f, int a) => holdings.firstWhere((h) => h.fund == f && h.account == accounts[a], orElse: () => Holding(f, accounts[a], 0, null));

  @override
  void initState() { super.initState(); Future.microtask(load); }
  @override
  void dispose() { for (final c in [unitsCtl, amountCtl, dateCtl, referenceCtl, tradeDateCtl, tradeUnitsCtl, tradeAmountCtl, baselineDateCtl]) { c.dispose(); } super.dispose(); }

  Future<void> load({bool force = false}) async {
    setState(() => loading = true);
    try {
      final r = await html.HttpRequest.request('$api/api/${force ? 'refresh' : 'state'}', method: force ? 'POST' : 'GET');
      final data = jsonDecode(r.responseText!) as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        final fs = data['funds'] as List;
        for (var i = 0; i < names.length; i++) {
          final row = fs[i] as Map;
          prices[i] = (row['price'] as num?)?.toDouble();
          previous[i] = (row['previous'] as num?)?.toDouble();
          dates[i] = row['date'] as String?;
        }
        holdings.clear();
        for (final row in data['holdings'] as List) {
          holdings.add(Holding(row['fund'] as int, row['account'] as String, (row['units'] as num).toInt(), (row['costPer10000'] as num?)?.toDouble()));
        }
        projection = [for (final r in data['projection'] as List) Point(r['date'] as String, (r['value'] as num).toDouble())];
        snapshots = [for (final r in data['snapshots'] as List) Point(r['date'] as String, (r['value'] as num).toDouble())];
        trades = [for (final t in data['trades'] as List) Map<String, dynamic>.from(t as Map)];
        baselineDate = (data['baseline'] as Map?)?['date'] as String?;
        if (baselineDateCtl.text.isEmpty) baselineDateCtl.text = baselineDate ?? '';
        final ledger = data['ledger'] as Map<String, dynamic>?;
        ledgerPoints = [for (final r in (ledger?['points'] as List? ?? [])) Point(r['date'] as String, (r['value'] as num).toDouble())];
        netFlow = (ledger?['cashFlow'] as num?)?.toDouble() ?? 0;
        marketChange = (ledger?['marketChange'] as num?)?.toDouble() ?? 0;

        status = data['error'] == null ? '公式CSV取得済み' : 'CSV取得に問題があります：${data['error']}';
        loading = false;
        fillEditor();
      });
    } catch (e) { if (mounted) setState(() { loading = false; status = '接続できません：server.dart の起動を確認してください。$e'; }); }
  }

  void fillEditor() {
    final h = holding(fund, account);
    unitsCtl.text = h.units.toString();
    mode = h.cost == null ? 3 : 1;
    amountCtl.text = h.cost == null ? '' : h.cost!.toStringAsFixed(2);
    dateCtl.text = dates[fund] ?? '';
    referenceCtl.clear();
    error = null;
  }

  Future<void> saveHolding() async {
    final units = int.tryParse(unitsCtl.text.replaceAll(',', '').trim());
    final amount = double.tryParse(amountCtl.text.replaceAll(',', '').trim());
    final refText = referenceCtl.text.replaceAll(',', '').trim();
    final ref = refText.isEmpty ? null : double.tryParse(refText);
    if (units == null || units < 0 || units > 1000000000000 ||
        (mode != 3 && (amount == null || !amount.isFinite || (mode != 0 && amount < 0))) ||
        (mode == 0 && (units == 0 || !RegExp(r'^\d{4}/\d{2}/\d{2}$').hasMatch(dateCtl.text.trim()))) ||
        (refText.isNotEmpty && (ref == null || !ref.isFinite || ref < 0))) {
      setState(() => error = '口数・金額・日付を確認してください。日付は YYYY/MM/DD 形式です。'); return;
    }
    final direct = mode == 3 ? null : mode == 1 ? amount : mode == 2 ? (units == 0 ? null : amount! * 10000 / units) : null;
    setState(() { saving = true; error = null; });
    try {
      final r = await html.HttpRequest.request('$api/api/holdings', method: 'POST', requestHeaders: {'Content-Type': 'application/json'}, sendData: jsonEncode({
        'fund': fund, 'account': accounts[account], 'units': units,
        'mode': mode == 0 ? 'gain' : 'direct', 'costPer10000': direct,
        'gain': mode == 0 ? amount : null, 'date': dateCtl.text.trim(), 'referenceValue': ref,
      }));
      final result = jsonDecode(r.responseText!) as Map<String, dynamic>;
      await load();
      if (!mounted) return;
      setState(() { page = 0; saving = false; });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(duration: const Duration(seconds: 8), content: Text(result['warning'] == null ? '保存しました' : '保存しました。${result['warning']}')));
    } catch (e) { if (mounted) setState(() { saving = false; error = '保存に失敗しました。CSVの日付とサーバーを確認してください：$e'; }); }
  }

  Future<void> confirmExit() async {
    final approved = await showDialog<bool>(context: context, builder: (dialogContext) => AlertDialog(
      title: const Text('アプリを終了しますか？'),
      content: const Text('保存済みのデータは残ります。\n終了すると、CSV取得と画面表示が停止します。'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('キャンセル')),
        FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('終了する')),
      ],
    ));
    if (approved != true || !mounted) return;
    try {
      final response = await html.HttpRequest.request('$api/api/shutdown', method: 'POST');
      final body = jsonDecode(response.responseText!) as Map<String, dynamic>;
      if (body['ok'] != true) throw StateError('終了指示を送れませんでした');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('終了処理を開始しました。Chromeのタブは必要に応じて閉じてください。')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('終了に失敗しました。専用起動BATから起動しているか確認してください：$e')));
    }
  }

  Widget card(Widget child) => Container(width: double.infinity, margin: const EdgeInsets.only(bottom: 14), padding: const EdgeInsets.all(18), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: const Color(0xffe1e7f0))), child: child);
  Widget small(String text) => Text(text, style: const TextStyle(color: Color(0xff64748b), fontSize: 12));
  Widget headline(String title, String value, {Color color = navy}) => card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [small(title), const SizedBox(height: 8), Text(value, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 23, color: color))]));

  Widget dashboard() {
    final total = holdings.fold<double>(0, (s, h) => s + h.value(prices[h.fund]));
    final daily = holdings.fold<double>(0, (s, h) => s + h.units * ((prices[h.fund] ?? 0) - (previous[h.fund] ?? 0)) / 10000);
    final known = holdings.where((h) => h.cost != null && prices[h.fund] != null && h.units > 0).toList();
    final basis = known.fold<double>(0, (s, h) => s + h.cost! * h.units / 10000);
    final gain = known.fold<double>(0, (s, h) => s + h.profit(prices[h.fund])!);
    final byFund = List.generate(names.length, (i) => holdings.where((h) => h.fund == i).fold<double>(0, (s, h) => s + h.value(prices[i])));
    final byAccount = List.generate(4, (i) => holdings.where((h) => h.account == accounts[i]).fold<double>(0, (s, h) => s + h.value(prices[h.fund])));
    final slices = pieMode == 0 ? byFund : byAccount;
    final labels = pieMode == 0 ? ['グローバルバランス', '資産形成の達人', '共創日本'] : accounts;
    final allPoints = chartMode == 0 ? projection : ledgerPoints;
    final now = dates.whereType<String>().toList()..sort();
    final last = now.isEmpty ? null : DateTime.tryParse(now.last.replaceAll('/', '-'));
    final days = {'1か月': 31, '3か月': 92, '6か月': 183, '1年': 366, '3年': 1096, '5年': 1827, '全期間': 100000};
    final cutoff = last?.subtract(Duration(days: days[period]!));
    final points = cutoff == null ? allPoints : allPoints.where((p) {
      final d = DateTime.tryParse(p.date.replaceAll('/', '-'));
      return d != null && !d.isBefore(cutoff);
    }).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(margin: const EdgeInsets.only(bottom: 14), padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(gradient: const LinearGradient(colors: [Color(0xffe7f3ff), Color(0xfff6fbff)]), borderRadius: BorderRadius.circular(16), border: Border.all(color: const Color(0xffcbdff5))),
      child: LayoutBuilder(builder: (context, c) => c.maxWidth < 550 ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        small('合計評価額'), Text(yen(total), style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w800, color: navy)),
        const Divider(), small('前営業日比'), Text(signed(daily), style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: daily >= 0 ? teal : Colors.red)),
        const SizedBox(height: 6), small('基準日：${dates.map((d) => d ?? '未取得').join(' / ')}')
      ]) : Row(children: [Expanded(flex: 3, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [small('合計評価額'), Text(yen(total), style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w800, color: navy)), small('基準日：${dates.map((d) => d ?? '未取得').join(' / ')}')])),
        Container(width: 1, height: 70, color: const Color(0xffc2d6ed)), const SizedBox(width: 22),
        Expanded(flex: 2, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [small('前営業日比'), Text(signed(daily), style: TextStyle(fontSize: 25, fontWeight: FontWeight.bold, color: daily >= 0 ? teal : Colors.red))]))
      ]))),
    headline('取得金額を登録した保有分の評価損益（${known.length}件）', known.isEmpty ? '未設定' : '${signed(gain)}  (${basis == 0 ? '率なし' : '${gain >= 0 ? '+' : ''}${(gain / basis * 100).toStringAsFixed(1)}%'})', color: gain >= 0 ? teal : Colors.red),
      card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('資産推移', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: navy)),
        Wrap(spacing: 8, children: [ChoiceChip(label: const Text('A 現在口数で過去を試算'), selected: chartMode == 0, onSelected: (_) => setState(() => chartMode = 0)), ChoiceChip(label: const Text('B 実際の記録'), selected: chartMode == 1, onSelected: (_) => setState(() => chartMode = 1))]),
        const SizedBox(height: 8), Wrap(spacing: 6, children: [for (final p in days.keys) ChoiceChip(label: Text(p), selected: period == p, onSelected: (_) => setState(() => period = p))]),
        const SizedBox(height: 12), if (points.isEmpty) const Padding(padding: EdgeInsets.all(20), child: Text('まだ表示できる記録がありません。')) else InteractiveLineChart(points: points, trades: chartMode == 1 ? trades : const []),
        if (chartMode == 1 && ledgerPoints.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text('表示可能期間：${ledgerPoints.first.date}〜${ledgerPoints.last.date}',
            style: const TextStyle(fontSize: 12, color: Color(0xff526780))),
          if (cutoff != null && DateTime.tryParse(ledgerPoints.first.date.replaceAll('/', '-')) != null &&
              cutoff.isBefore(DateTime.parse(ledgerPoints.first.date.replaceAll('/', '-'))))
            const Padding(padding: EdgeInsets.only(top: 4), child: Text(
              '選択した期間の一部は記録開始前のため、表示できる範囲のみ表示しています。',
              style: TextStyle(fontSize: 12, color: Color(0xff526780)))),
        ],
        if (chartMode == 1) ...[
          const SizedBox(height: 12),
          const Text('● 青：購入　● オレンジ：売却（取引日に基準価額がある場合）', style: TextStyle(fontSize: 12, color: navy)),
          if (ledgerPoints.isNotEmpty) Text('Bの最新再計算額：${yen(ledgerPoints.last.value)}（${ledgerPoints.last.date}）',
            style: const TextStyle(color: navy, fontWeight: FontWeight.bold)),
          Text('購入・売却による純増減：${signed(netFlow)}', style: const TextStyle(color: blue, fontWeight: FontWeight.bold)),
          Text('運用による増減：${signed(marketChange)}', style: TextStyle(color: marketChange >= 0 ? teal : Colors.red, fontWeight: FontWeight.bold)),
          small('取引記録の開始基準日：${baselineDate ?? '未設定'}。購入金額・売却金額を資金移動として集計します。'),
        ],
        const SizedBox(height: 8), small(chartMode == 0 ? 'A：現在の口数を過去も保有していたと仮定した参考値です。実際の過去残高ではありません。' : 'B：現在の初期残高と取引履歴、公式CSVから再計算した参考推移です。誤登録の解除は過去の計算にも反映します。保存済みスナップショットは別に保持し、表示には使いません。実際の購入日以前の残高は復元できません。')
      ])),
      card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('銘柄別の構成比', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: navy)),
      const SizedBox(height: 8), Wrap(spacing: 8, children: [ChoiceChip(label: const Text('銘柄別'), selected: pieMode == 0, onSelected: (_) => setState(() => pieMode = 0)), ChoiceChip(label: const Text('口座区分別'), selected: pieMode == 1, onSelected: (_) => setState(() => pieMode = 1))]),
      const SizedBox(height: 12), LayoutBuilder(builder: (context, c) {
        final donut = SizedBox(width: 225, height: 225, child: CustomPaint(painter: PiePainter(slices), child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [const Text('合計', style: TextStyle(fontWeight: FontWeight.bold, color: navy)), Text(yen(total), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: navy))]))));
        final legend = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [for (var i = 0; i < slices.length; i++) if (slices[i] > 0) Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Row(children: [Container(width: 13, height: 13, decoration: BoxDecoration(color: chartColors[i], borderRadius: BorderRadius.circular(3))), const SizedBox(width: 9), Expanded(child: Text(labels[i], style: const TextStyle(fontWeight: FontWeight.w600))), const SizedBox(width: 8), Text('${(slices[i] / total * 100).toStringAsFixed(1)}%  ${yen(slices[i])}')]))]);
        return c.maxWidth < 570 ? Column(children: [donut, const SizedBox(height: 8), legend]) : Row(children: [donut, const SizedBox(width: 20), Expanded(child: legend)]);
      }),
    ])),
    const Padding(padding: EdgeInsets.only(bottom: 12), child: Text('銘柄・口座区分別の内訳', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold))),
      ...holdings.where((h) => h.units > 0).map((h) => card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('${names[h.fund]}  /  ${h.account}', style: const TextStyle(fontWeight: FontWeight.bold)), const SizedBox(height: 8), Text(yen(h.value(prices[h.fund])), style: const TextStyle(fontSize: 21, fontWeight: FontWeight.bold)), small('${digits(h.units)}口 / 基準価額 ${prices[h.fund] == null ? '未取得' : yen(prices[h.fund]!)}（1万口あたり）'), const Divider(), Text(h.profit(prices[h.fund]) == null ? '評価損益：未設定' : '評価損益：${signed(h.profit(prices[h.fund])!)}', style: const TextStyle(color: teal))]))),
      card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(status, style: const TextStyle(fontSize: 12)), const SizedBox(height: 8), OutlinedButton.icon(onPressed: loading ? null : () => load(force: true), icon: const Icon(Icons.refresh), label: const Text('公式CSVを更新'))])),
    ]);
  }

  Widget settings() => card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    const Text('保有口数・取得金額の設定', style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
    const SizedBox(height: 12), const Text('銘柄'),
    DropdownButtonFormField<int>(value: fund, isExpanded: true, items: [for (var i = 0; i < names.length; i++) DropdownMenuItem(value: i, child: Text(names[i], overflow: TextOverflow.ellipsis))], onChanged: (v) => setState(() { fund = v!; fillEditor(); })),
    const SizedBox(height: 12), const Text('口座区分'),
    DropdownButtonFormField<int>(value: account, items: [for (var i = 0; i < 4; i++) DropdownMenuItem(value: i, child: Text(accounts[i]))], onChanged: (v) => setState(() { account = v!; fillEditor(); })),
    const SizedBox(height: 12), TextField(controller: unitsCtl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '保有口数（必須）', suffixText: '口', border: OutlineInputBorder())),
    const SizedBox(height: 16), const Text('取得金額の登録方法', style: TextStyle(fontWeight: FontWeight.bold)),
    RadioListTile<int>(title: const Text('評価損益額から自動計算'), value: 0, groupValue: mode, onChanged: (v) => setState(() { mode = v!; amountCtl.clear(); })),
    RadioListTile<int>(title: const Text('平均取得単価を入力'), value: 1, groupValue: mode, onChanged: (v) => setState(() { mode = v!; amountCtl.clear(); })),
    RadioListTile<int>(title: const Text('現在保有分の取得金額を入力'), value: 2, groupValue: mode, onChanged: (v) => setState(() { mode = v!; amountCtl.clear(); })),
    RadioListTile<int>(title: const Text('登録しない'), value: 3, groupValue: mode, onChanged: (v) => setState(() { mode = v!; amountCtl.clear(); })),
    if (mode != 3) TextField(controller: amountCtl, keyboardType: const TextInputType.numberWithOptions(signed: true, decimal: true), decoration: InputDecoration(labelText: mode == 0 ? 'マイページの評価損益額（±）' : mode == 1 ? '平均取得単価' : '取得金額', suffixText: mode == 1 ? '円 / 1万口' : '円', border: const OutlineInputBorder())),
    if (mode == 0) ...[const SizedBox(height: 12), TextField(controller: dateCtl, decoration: const InputDecoration(labelText: '評価基準日 YYYY/MM/DD', border: OutlineInputBorder())), const SizedBox(height: 12), TextField(controller: referenceCtl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'マイページの評価額（任意・照合用）', suffixText: '円', border: OutlineInputBorder()))],
    if (error != null) Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: Text(error!, style: const TextStyle(color: Colors.red))),
    const SizedBox(height: 20), SizedBox(width: double.infinity, child: FilledButton.icon(onPressed: saving ? null : saveHolding, icon: const Icon(Icons.save), label: const Padding(padding: EdgeInsets.all(10), child: Text('保存してダッシュボードへ')))),
    if (holding(fund, account).units != 0 || holding(fund, account).cost != null) ...[
    const SizedBox(height: 10), OutlinedButton.icon(
      onPressed: saving ? null : () => safeAction('保有設定を解除しますか？',
        '${names[fund]} ／ ${accounts[account]}\n保有口数と取得金額を0にします。売却履歴は作りません。',
        '/api/holding/remove', {'fund':fund, 'account':accounts[account]}),
      icon: const Icon(Icons.delete_outline), label: const Text('登録を解除')),
    ],
    const SizedBox(height: 12), small('既存データを移行した場合は「特定」に仮配置します。正しい口座区分に登録し直してください。'),
  ]));

  bool get cannotSell => tradeType == 1 && holding(tradeFund, tradeAccount).units <= 0;
  String get noHoldingMessage => 'この銘柄・口座区分には保有口数がありません。売却できません。';

  Future<void> saveTrade() async {
    if (cannotSell) { setState(() => tradeError = noHoldingMessage); return; }
    final uText = tradeUnitsCtl.text.replaceAll(',', '').trim();
    final aText = tradeAmountCtl.text.replaceAll(',', '').trim();
    final units = uText.isEmpty || sellAll ? null : int.tryParse(uText);
    final amount = aText.isEmpty ? null : double.tryParse(aText);
    if ((!sellAll && units == null && amount == null) ||
        (uText.isNotEmpty && !sellAll && (units == null || units <= 0)) ||
        (aText.isNotEmpty && (amount == null || !amount.isFinite || amount <= 0)) ||
        !RegExp(r'^\d{4}/\d{2}/\d{2}$').hasMatch(tradeDateCtl.text.trim())) {
      setState(() => tradeError = '日付・取引口数・金額を確認してください。'); return;
    }
    setState(() { saving = true; tradeError = null; });
    try {
      final response = html.HttpRequest();
      response.open('POST', '$api/api/trades');
      response.setRequestHeader('Content-Type', 'application/json');
      response.send(jsonEncode({
        'fund': tradeFund, 'account': accounts[tradeAccount], 'type': tradeType == 0 ? '購入' : '売却',
        'date': tradeDateCtl.text.trim(), 'units': units, 'amount': amount, 'all': sellAll,
      }));
      await response.onLoadEnd.first;
      if (response.status != 200) {
        String message = '保存できませんでした（HTTP ${response.status}）。';
        try {
          final body = jsonDecode(response.responseText ?? '');
          if (body is Map && body['error'] is String) message = body['error'] as String;
        } catch (_) {}
        if (mounted) setState(() { saving = false; tradeError = message; });
        return;
      }
      final result = jsonDecode(response.responseText!) as Map<String, dynamic>;
      await load();
      if (!mounted) return;
      setState(() { saving = false; tradeUnitsCtl.clear(); tradeAmountCtl.clear(); sellAll = false; });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('保存しました：${digits(result['units'] as num)}口 / ${yen(result['amount'] as num)}${result['estimated'] == true ? '（CSV基準価額から概算）' : ''}')));
    } catch (e) {
      if (mounted) setState(() { saving = false; tradeError = '通信または保存に失敗しました。サーバーの状態を確認してください。'; });
    }
  }

  Future<void> safeAction(String title, String detail, String path, Map<String, dynamic> payload) async {
    final isTrade = path == '/api/trade/cancel';
    final lines = detail.split('\n').where((line) => line.trim().isNotEmpty).toList();
    final yes = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800, color: navy)),
      content: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 430), child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (lines.isNotEmpty) Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: const Color(0xFFE4F0FF), borderRadius: BorderRadius.circular(10)), child: Text(lines.first, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.bold, color: navy))),
          const SizedBox(height: 10),
          for (final line in lines.skip(1)) Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(color: line.contains('→') ? const Color(0xFFF2F7FF) : Colors.white, border: Border.all(color: const Color(0xFFD8E4F4)), borderRadius: BorderRadius.circular(8)),
            child: Text(line, style: TextStyle(fontWeight: line.contains('→') ? FontWeight.w700 : FontWeight.normal, color: navy)))),
          const SizedBox(height: 12),
          const Row(children: [Icon(Icons.verified_user_outlined, color: Color(0xFF16804B), size: 19), SizedBox(width: 8), Expanded(child: Text('実行前にJSONを自動バックアップします。', style: TextStyle(fontSize: 13)))]),
        ]))),
      actionsPadding: const EdgeInsets.fromLTRB(18, 4, 18, 18),
      actions: [Row(children: [Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('キャンセル'))),
        const SizedBox(width: 10), Expanded(child: OutlinedButton(
          style: OutlinedButton.styleFrom(foregroundColor: Colors.red.shade800, side: BorderSide(color: Colors.red.shade600)),
          onPressed: () => Navigator.pop(ctx, true), child: Text(isTrade ? '登録を取り消す' : '登録を解除', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold))))])],
    ));
    if (yes != true || saving) return;
    setState(() => saving = true);
    try {
      final r = await html.HttpRequest.request('$api$path', method: 'POST',
        requestHeaders: {'Content-Type': 'application/json'}, sendData: jsonEncode(payload));
      if (r.status != 200) throw StateError((jsonDecode(r.responseText ?? '{}') as Map)['error']?.toString() ?? '操作できません');
      await load(force: true);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('処理が完了しました。バックアップも保存しました。')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('操作を中止しました：$e')));
    } finally { if (mounted) setState(() => saving = false); }
  }

  Future<void> saveBaselineDate() async {
    final proposed = baselineDateCtl.text.trim();
    if (!RegExp(r'^\d{4}/\d{2}/\d{2}$').hasMatch(proposed) ||
        DateTime.tryParse(proposed.replaceAll('/', '-')) == null) {
      setState(() => baselineError = '日付はYYYY/MM/DD形式で入力してください。');
      return;
    }
    if (trades.isNotEmpty) {
      setState(() => baselineError = '取引履歴があるため記録開始日を変更できません。');
      return;
    }
    final confirmed = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('記録開始日を変更しますか？'),
      content: Text('記録開始日を $proposed に変更します。現在の保有口数を、この日時点の初期残高として扱います。取引を登録すると開始日は変更できなくなります。変更前にJSONをバックアップします。'),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('キャンセル')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('変更する'))],
    ));
    if (confirmed != true || !mounted) return;
    setState(() { saving = true; baselineError = null; });
    try {
      final r = html.HttpRequest();
      r.open('POST', '$api/api/baseline/date');
      r.setRequestHeader('Content-Type', 'application/json');
      r.send(jsonEncode({'date': proposed}));
      await r.onLoadEnd.first;
      if (r.status != 200) {
        String message = '変更できませんでした（HTTP ${r.status}）。';
        try { final body = jsonDecode(r.responseText ?? ''); if (body is Map && body['error'] is String) message = body['error'] as String; } catch (_) {}
        if (mounted) setState(() => baselineError = message);
        return;
      }
      baselineDate = proposed;
      await load(force: true);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('記録開始日を変更しました。')));
    } catch (_) {
      if (mounted) setState(() => baselineError = '通信に失敗しました。Dartサーバーを確認してください。');
    } finally { if (mounted) setState(() => saving = false); }
  }

  Widget transactions() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('取引履歴', style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
      const SizedBox(height: 8), small('記録開始基準日：${baselineDate ?? '未設定'}。それ以前の取引は登録しません。'),
      const SizedBox(height: 12),
      TextField(controller: baselineDateCtl, enabled: trades.isEmpty && !saving,
        decoration: const InputDecoration(labelText: '記録開始基準日（YYYY/MM/DD）', border: OutlineInputBorder())),
      const SizedBox(height: 8),
      Align(alignment: Alignment.centerLeft, child: OutlinedButton.icon(
        onPressed: trades.isEmpty && !saving ? saveBaselineDate : null,
        icon: const Icon(Icons.event), label: const Text('記録開始日を変更'))),
      if (trades.isNotEmpty) small('取引履歴があるため、記録開始日は変更できません。'),
      if (baselineError != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(baselineError!, style: const TextStyle(color: Colors.red))),
      const SizedBox(height: 8), small('初期保有口数は記録開始日時点の口数にしてください。現在の口数を入力すると過去の購入分が二重計上されることがあります。'),
      if (trades.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Text('まだ登録した取引はありません。')),
      for (final t in trades.reversed.take(30)) Padding(padding: const EdgeInsets.symmetric(vertical: 7), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${t['date']}  ${t['type']}  ${t['account']}', style: const TextStyle(fontWeight: FontWeight.bold)),
        small('${names[t['fund'] as int]}  ${digits(t['units'] as num)}口  ${yen(t['amount'] as num)}'),
        if (t['beforeUnits'] is int && t.containsKey('beforeCostPer10000') && !trades.skip(trades.indexOf(t) + 1).any((x) => x['fund'] == t['fund'] && x['account'] == t['account']))
          OutlinedButton.icon(onPressed: saving ? null : () => safeAction('取引の登録を取り消しますか？',
            '${names[t['fund'] as int]} ／ ${t['account']}\n${t['date']} ${t['type']}：${digits(t['units'] as num)}口 ／ ${yen(t['amount'] as num)}\n'
            '保有口数：${digits(holding(t['fund'] as int, accounts.indexOf(t['account'] as String)).units)}口 → ${digits(t['beforeUnits'] as num)}口\n'
            '平均取得単価：${holding(t['fund'] as int, accounts.indexOf(t['account'] as String)).cost?.toStringAsFixed(2) ?? '未登録'}円 → ${(t['beforeCostPer10000'] as num?)?.toStringAsFixed(2) ?? '未登録'}円\n'
            'アプリ内の登録のみ取り消します。実際の投資信託の注文には影響しません。',
            '/api/trade/cancel', {'id':t['id']}),
            icon: const Icon(Icons.undo), label: const Text('登録を取り消す'))
        else small('取消不可：後続取引または復元情報不足'),
        const Divider(),
      ])),
    ])),
    card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('取引を登録', style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
      const SizedBox(height: 8), Wrap(spacing: 8, children: [
        ChoiceChip(label: const Text('購入'), selected: tradeType == 0, onSelected: (_) => setState(() { tradeType = 0; sellAll = false; })),
        ChoiceChip(label: const Text('売却'), selected: tradeType == 1, onSelected: (_) => setState(() => tradeType = 1)),
      ]),
      const SizedBox(height: 12), TextField(controller: tradeDateCtl, decoration: const InputDecoration(labelText: '約定日（YYYY/MM/DD）', border: OutlineInputBorder())),
      const SizedBox(height: 12), DropdownButtonFormField<int>(value: tradeFund, isExpanded: true, decoration: const InputDecoration(labelText: '銘柄', border: OutlineInputBorder()), items: [for (var i = 0; i < names.length; i++) DropdownMenuItem(value: i, child: Text(names[i], overflow: TextOverflow.ellipsis))], onChanged: (v) => setState(() => tradeFund = v!)),
      const SizedBox(height: 12), DropdownButtonFormField<int>(value: tradeAccount, decoration: const InputDecoration(labelText: '口座区分', border: OutlineInputBorder()), items: [for (var i = 0; i < accounts.length; i++) DropdownMenuItem(value: i, child: Text(accounts[i]))], onChanged: (v) => setState(() => tradeAccount = v!)),
      const SizedBox(height: 12), TextField(controller: tradeUnitsCtl, enabled: !sellAll, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '取引口数（任意）', suffixText: '口', border: OutlineInputBorder())),
      if (cannotSell) Padding(padding: const EdgeInsets.only(top: 10), child: Text(noHoldingMessage, style: const TextStyle(color: Colors.red))),
      if (tradeType == 1) CheckboxListTile(contentPadding: EdgeInsets.zero, title: const Text('保有口数をすべて売却'), value: sellAll, onChanged: (v) => setState(() { sellAll = v ?? false; if (sellAll) { tradeUnitsCtl.clear(); tradeAmountCtl.clear(); } })),
      const SizedBox(height: 12), TextField(controller: tradeAmountCtl, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: tradeType == 0 ? '購入金額（任意）' : '売却金額（任意）', suffixText: '円', border: const OutlineInputBorder())),
      if (tradeError != null) Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Text(tradeError!, style: const TextStyle(color: Colors.red))),
      const SizedBox(height: 16), SizedBox(width: double.infinity, child: FilledButton.icon(onPressed: saving || cannotSell ? null : saveTrade, icon: const Icon(Icons.save), label: const Padding(padding: EdgeInsets.all(10), child: Text('取引を保存する')))),
      const SizedBox(height: 12), small('口数または金額のどちらか一方で登録できます。未入力側は約定日の公式CSV基準価額で概算します。実際の約定内容と照合してください。'),
      const SizedBox(height: 8), small('取引は日付順に登録します。初期残高を基準に、購入・売却を加減して保有口数を更新します。'),
    ])),
  ]);

  @override
  Widget build(BuildContext context) => Scaffold(body: SafeArea(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 980), child: ListView(padding: const EdgeInsets.all(18), children: [
    Row(children: [
      const Expanded(child: Text('資産ダッシュボード', style: TextStyle(fontSize: 25, fontWeight: FontWeight.w800, color: navy))),
      OutlinedButton.icon(onPressed: confirmExit, icon: const Icon(Icons.power_settings_new, size: 19), label: const Text('アプリを終了')),
    ]), small('セゾン投信 ポートフォリオ'), const SizedBox(height: 16),
    Wrap(spacing: 8, children: [ChoiceChip(label: const Text('📊 ダッシュボード'), selected: page == 0, onSelected: (_) => setState(() => page = 0)), ChoiceChip(label: const Text('⚙ 保有口数の設定'), selected: page == 1, onSelected: (_) => setState(() { page = 1; fillEditor(); })), ChoiceChip(label: const Text('取引履歴'), selected: page == 2, onSelected: (_) => setState(() { page = 2; tradeDateCtl.text = dates[tradeFund] ?? ''; }))]),
    const SizedBox(height: 16), if (page == 0) dashboard() else if (page == 1) settings() else transactions(), small('※ 価格は1万口あたり。表示額は税金・売却費用を考慮しない概算です。'),
  ])))));
}

class PiePainter extends CustomPainter {
  PiePainter(this.values);
  final List<double> values;
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) * .46;
    final rect = Rect.fromCircle(center: center, radius: radius);
    final total = values.fold<double>(0, (a, b) => a + b);
    if (total <= 0) { canvas.drawCircle(center, radius, Paint()..color = const Color(0xffe5edf5)); return; }
    var start = -math.pi / 2;
    for (var i = 0; i < values.length; i++) {
      final sweep = values[i] / total * math.pi * 2;
      canvas.drawArc(rect, start, sweep, true, Paint()..color = chartColors[i]);
      if (values[i] / total >= .08) {
        final angle = start + sweep / 2;
        final pos = center + Offset(math.cos(angle), math.sin(angle)) * radius * .81;
        final label = TextPainter(text: TextSpan(text: '${(values[i] / total * 100).toStringAsFixed(1)}%', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)), textDirection: TextDirection.ltr)..layout();
        label.paint(canvas, pos - Offset(label.width / 2, label.height / 2));
      }
      start += sweep;
    }
    canvas.drawCircle(center, radius * .61, Paint()..color = Colors.white);
  }
  @override
  bool shouldRepaint(covariant PiePainter old) => true;
}

class InteractiveLineChart extends StatefulWidget {
  const InteractiveLineChart({super.key, required this.points, this.trades = const []});
  final List<Point> points;
  final List<Map<String, dynamic>> trades;
  @override
  State<InteractiveLineChart> createState() => _InteractiveLineChartState();
}

class _InteractiveLineChartState extends State<InteractiveLineChart> {
  int? selected;
  void selectAt(Offset local, double width) {
    if (widget.points.isEmpty) return;
    final fraction = ((local.dx - 52) / math.max(1.0, width - 64)).clamp(0.0, 1.0);
    final index = (fraction * (widget.points.length - 1)).round();
    if (index != selected) setState(() => selected = index);
  }
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, constraints) {
    final width = constraints.maxWidth;
    final index = selected != null && selected! < widget.points.length ? selected : null;
    final selectedDate = index == null ? null : widget.points[index].date;
    final matching = widget.trades.where((t) => t['date'] == selectedDate).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(height: 230, child: MouseRegion(
        onHover: (event) => selectAt(event.localPosition, width),
        onExit: (_) => setState(() => selected = null),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (event) => selectAt(event.localPosition, width),
          child: CustomPaint(painter: LinePainter(widget.points, selectedIndex: index, trades: widget.trades)),
        ),
      )),
      const SizedBox(height: 8),
      Container(
        constraints: const BoxConstraints(minHeight: 58),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(color: const Color(0xffedf4fc), borderRadius: BorderRadius.circular(9), border: Border.all(color: const Color(0xffd5e3f3))),
        child: index == null
          ? const Text('グラフ上にマウスを重ねると、日付・評価額・取引内容をここに表示します。', style: TextStyle(fontSize: 12, color: Color(0xff526780)))
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${widget.points[index].date}　${yen(widget.points[index].value)}', style: const TextStyle(fontWeight: FontWeight.bold, color: navy)),
              if (matching.isEmpty) const Padding(padding: EdgeInsets.only(top: 4), child: Text('この日の登録取引はありません。', style: TextStyle(fontSize: 12))),
              for (final t in matching) Padding(padding: const EdgeInsets.only(top: 4), child: Text('${t['type']}  ${names[t['fund'] as int]} / ${t['account']}　${digits(t['units'] as num)}口　${yen(t['amount'] as num)}', style: const TextStyle(fontSize: 12))),
            ]),
      ),
    ]);
  });
}

class LinePainter extends CustomPainter {
  LinePainter(this.points, {this.selectedIndex, this.trades = const []});
  final List<Point> points;
  final int? selectedIndex;
  final List<Map<String, dynamic>> trades;
  @override
  void paint(Canvas canvas, Size size) {
    final left = 52.0, top = 14.0, right = size.width - 12, bottom = size.height - 30;
    if (right <= left || bottom <= top) return;
    var minY = points.map((p) => p.value).reduce(math.min);
    var maxY = points.map((p) => p.value).reduce(math.max);
    if (maxY == minY) { minY = math.max(0.0, minY * .9); maxY = maxY == 0 ? 1 : maxY * 1.1; }
    final span = maxY - minY;
    final text = TextPainter(textDirection: TextDirection.ltr);
    for (var i = 0; i <= 3; i++) {
      final y = top + (bottom - top) * i / 3;
      canvas.drawLine(Offset(left, y), Offset(right, y), Paint()..color = const Color(0xffe3eaf2));
      final v = maxY - span * i / 3;
      text.text = TextSpan(text: '${(v / 10000).toStringAsFixed(0)}万', style: const TextStyle(fontSize: 10, color: Color(0xff64748b)));
      text.layout(); text.paint(canvas, Offset(0, y - 7));
    }
    final path = Path();
    for (var i = 0; i < points.length; i++) {
      final x = left + (right - left) * (points.length == 1 ? .5 : i / (points.length - 1));
      final y = bottom - (points[i].value - minY) / span * (bottom - top);
      if (i == 0) { path.moveTo(x, y); } else { path.lineTo(x, y); }
    }
    final linePaint = Paint()..color = blue..strokeWidth = 2.5..style = PaintingStyle.stroke..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, linePaint);
    // Draw one marker per transaction date present in the plotted NAV series.
    // A mixed purchase/sale day gets two adjacent dots.
    final byDate = <String, Set<String>>{};
    for (final t in trades) {
      final d = t['date']; final type = t['type'];
      if (d is String && (type == '購入' || type == '売却')) {
        byDate.putIfAbsent(d, () => <String>{}).add(type as String);
      }
    }
    for (var i = 0; i < points.length; i++) {
      final types = byDate[points[i].date];
      if (types == null) continue;
      final x = left + (right - left) * (points.length == 1 ? .5 : i / (points.length - 1));
      final y = bottom - (points[i].value - minY) / span * (bottom - top);
      var shift = types.length == 2 ? -4.0 : 0.0;
      for (final type in ['購入', '売却']) {
        if (!types.contains(type)) continue;
        final color = type == '購入' ? const Color(0xff2563eb) : const Color(0xffea580c);
        canvas.drawCircle(Offset(x + shift, y), 5.5, Paint()..color = Colors.white);
        canvas.drawCircle(Offset(x + shift, y), 4, Paint()..color = color);
        shift += 8;
      }
    }
    if (selectedIndex != null && selectedIndex! < points.length) {
      final i = selectedIndex!;
      final x = left + (right - left) * (points.length == 1 ? .5 : i / (points.length - 1));
      final y = bottom - (points[i].value - minY) / span * (bottom - top);
      canvas.drawLine(Offset(x, top), Offset(x, bottom), Paint()..color = blue.withOpacity(.45)..strokeWidth = 1);
      canvas.drawCircle(Offset(x, y), 5, Paint()..color = Colors.white);
      canvas.drawCircle(Offset(x, y), 3, Paint()..color = blue);
    }
    for (final index in {0, points.length - 1}) {
      final x = left + (right - left) * (points.length == 1 ? .5 : index / (points.length - 1));
      text.text = TextSpan(text: points[index].date.substring(5), style: const TextStyle(fontSize: 10, color: Color(0xff64748b)));
      text.layout(); text.paint(canvas, Offset((x - text.width / 2).clamp(0, size.width - text.width).toDouble(), bottom + 7));
    }
  }
  @override
  bool shouldRepaint(covariant LinePainter old) => true;
}
