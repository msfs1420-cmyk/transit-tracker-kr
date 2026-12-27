#!/usr/bin/env bash
set -euo pipefail

mkdir -p lib/services lib/widgets

# 1. 지하철 노선명 매핑 + 실시간 혼잡도 파싱/보강
cat <<'EOF' > lib/services/subway_api_service.dart
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../config/api_config.dart';
import '../models/transit_models.dart';

class SubwayApiService {
  final Map<String, DateTime> _lastFetch = {};
  final Map<String, List<TransitArrival>> _cache = {};

  static String lineLabel(String subwayId) {
    switch (subwayId) {
      case '1001': return '1호선';
      case '1002': return '2호선';
      case '1003': return '3호선';
      case '1004': return '4호선';
      case '1005': return '5호선';
      case '1006': return '6호선';
      case '1007': return '7호선';
      case '1008': return '8호선';
      case '1009': return '9호선';
      case '1063': return '경의중앙선';
      case '1065': return '공항철도';
      case '1067': return '경춘선';
      case '1075': return '수인분당선';
      case '1077': return '신분당선';
      case '1092': return '우이신설선';
      case '1093': return '서해선';
      case '1094': return 'GTX-A';
      case '1032': return 'GTX-A(연계)';
      default:
        if (subwayId.isEmpty) return '지하철';
        return subwayId.endsWith('호선') ? subwayId : '노선 $subwayId';
    }
  }

  String _resolveCongestion(Map<String, dynamic> m, String line, DateTime now) {
    for (final k in ['congestion', 'trainCongestion', 'lstrmCong', 'trnsitCo']) {
      final v = (m[k] ?? '').toString().trim();
      if (v.isNotEmpty && v != 'null') {
        if (v.contains('혼잡') || v == '3' || v == 'HIGH') return '혼잡(실시간)';
        if (v.contains('보통') || v == '2' || v == 'MID') return '보통(실시간)';
        if (v.contains('여유') || v == '1' || v == 'LOW') return '여유(실시간)';
      }
    }

    final h = now.hour;
    final isRush = (h >= 7 && h <= 9) || (h >= 18 && h <= 20);
    if (line.contains('3호선') || line.contains('2호선') || line.contains('9호선')) {
      return isRush ? '혼잡(추정)' : '보통(추정)';
    }
    return isRush ? '보통(추정)' : '여유(추정)';
  }

  Future<List<TransitArrival>> fetchArrivals(String stationName) async {
    final cleanName = stationName.replaceAll(RegExp(r'\(.*?\)'), '').trim();
    final now = DateTime.now();
    final prev = _lastFetch[cleanName];
    if (prev != null &&
        now.difference(prev).inSeconds < 45 &&
        _cache[cleanName] != null) {
      return _cache[cleanName]!;
    }

    final encoded = Uri.encodeComponent(cleanName);
    final url = Uri.parse(
      '${ApiConfig.seoulSubwayArrivalBase}/${ApiConfig.seoulSubwayKey}/json/realtimeStationArrival/0/30/$encoded',
    );

    final res = await http.get(url).timeout(const Duration(seconds: 12));
    if (res.statusCode != 200) {
      throw Exception('지하철 HTTP ${res.statusCode}');
    }

    final data = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    final list = (data['realtimeArrivalList'] as List<dynamic>? ?? []);

    final seen = <String>{};
    final parsed = <TransitArrival>[];

    for (final raw in list) {
      final m = raw as Map<String, dynamic>;
      final subwayId = (m['subwayId'] ?? '').toString();
      final line = lineLabel(subwayId);
      final dir = (m['trainLineNm'] ?? m['bstatnNm'] ?? '').toString();
      final arvlMsg2 = (m['arvlMsg2'] ?? '').toString();
      final sec = int.tryParse((m['barvlDt'] ?? '0').toString()) ?? 0;
      final stops = _extractStops(arvlMsg2);

      final key = '$line|$dir|$stops|$arvlMsg2';
      if (!seen.add(key)) continue;

      final btrainMsg = (m['btrainSttus'] ?? '').toString();
      parsed.add(
        TransitArrival(
          mode: 'SUBWAY',
          lineOrRoute: line,
          direction: dir,
          stopsRemaining: stops,
          secondsRemaining: sec,
          congestion: _resolveCongestion(m, line, now),
          isExpress: btrainMsg.contains('급행') || arvlMsg2.contains('급행'),
          isLastTrain: (m['lstTrainYn'] ?? '0').toString() == '1',
          rawMessage: arvlMsg2,
        ),
      );
    }

    parsed.sort((a, b) => a.secondsRemaining.compareTo(b.secondsRemaining));
    _lastFetch[cleanName] = now;
    _cache[cleanName] = parsed;
    return parsed;
  }

  int _extractStops(String msg) {
    final match = RegExp(r'(\d+)\s*번째\s*전').firstMatch(msg);
    if (match != null) return int.tryParse(match.group(1)!) ?? 0;
    if (msg.contains('전역')) return 1;
    return 0;
  }
}
EOF

# 2. 알림 탭 위젯 (출·도착 알림 규칙 추가/토글 + 재난 감시 상태)
cat <<'EOF' > lib/widgets/alert_rules_tab.dart
import 'package:flutter/material.dart';

class AlertRule {
  final String target;
  final int minutesBefore;
  bool enabled;

  AlertRule({
    required this.target,
    required this.minutesBefore,
    this.enabled = true,
  });
}

class AlertRulesTab extends StatefulWidget {
  final String bannerMsg;

  const AlertRulesTab({super.key, required this.bannerMsg});

  @override
  State<AlertRulesTab> createState() => _AlertRulesTabState();
}

class _AlertRulesTabState extends State<AlertRulesTab> {
  final _targetCtrl = TextEditingController(text: '연신내 3호선');
  int _minutes = 5;
  bool _disasterAlert = true;

  final List<AlertRule> _rules = [
    AlertRule(target: '연신내역 (등교)', minutesBefore: 5, enabled: true),
    AlertRule(target: '불광역 (하교)', minutesBefore: 3, enabled: true),
  ];

  @override
  void dispose() {
    _targetCtrl.dispose();
    super.dispose();
  }

  void _addRule() {
    final t = _targetCtrl.text.trim();
    if (t.isEmpty) return;
    setState(() {
      _rules.insert(0, AlertRule(target: t, minutesBefore: _minutes, enabled: true));
      _targetCtrl.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          color: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          child: SwitchListTile(
            title: const Text('긴급재난·돌발 알림', style: TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text(widget.bannerMsg),
            value: _disasterAlert,
            onChanged: (v) => setState(() => _disasterAlert = v),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          color: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('출·도착 알림 추가', style: TextStyle(fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _targetCtrl,
                        decoration: const InputDecoration(
                          hintText: '역명 또는 버스번호',
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    DropdownButton<int>(
                      value: _minutes,
                      items: const [2, 3, 5, 10]
                          .map((m) => DropdownMenuItem(value: m, child: Text('$m분 전')))
                          .toList(),
                      onChanged: (v) => setState(() => _minutes = v ?? 5),
                    ),
                    const SizedBox(width: 6),
                    FilledButton(onPressed: _addRule, child: const Text('추가')),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        ..._rules.map(
          (r) => Card(
            color: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            child: SwitchListTile(
              title: Text(r.target, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text('도착 ${r.minutesBefore}분 전 알림'),
              value: r.enabled,
              onChanged: (v) => setState(() => r.enabled = v),
            ),
          ),
        ),
      ],
    );
  }
}
EOF

# 3. main.dart: 알림 탭 연결 + 경로 탭 스왑/환승 힌트 추가
python3 -c '
p = "lib/main.dart"
s = open(p, encoding="utf-8").read()

if "alert_rules_tab.dart" not in s:
    s = s.replace(
        "import '\''widgets/subway_route_diagram.dart'\'';",
        "import '\''widgets/subway_route_diagram.dart'\'';\nimport '\''widgets/alert_rules_tab.dart'\'';",
    )

old_swap = """                  Expanded(
                    child: TextField(
                      controller: _fromCtrl,
                      decoration: const InputDecoration(labelText: '\''출발역'\'', isDense: true),
                    ),
                  ),"""
new_swap = """                  Expanded(
                    child: TextField(
                      controller: _fromCtrl,
                      decoration: const InputDecoration(labelText: '\''출발역'\'', isDense: true),
                    ),
                  ),
                  IconButton(
                    onPressed: () {
                      final tmp = _fromCtrl.text;
                      _fromCtrl.text = _toCtrl.text;
                      _toCtrl.text = tmp;
                      _searchRoute();
                    },
                    icon: const Text('\''⇄'\'', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                  ),"""
s = s.replace(old_swap, new_swap, 1)

old_else = """          ] else
            const Expanded(
              child: Center(
                child: Text('\''출·도착/재난 알림 설정은 다음 패치에서 연결됩니다.'\''),
              ),
            ),"""
new_else = """          ] else
            Expanded(
              child: AlertRulesTab(bannerMsg: _bannerMsg),
            ),"""
s = s.replace(old_else, new_else, 1)

open(p, "w", encoding="utf-8").write(s)
'

echo "✅ fix_v7.sh 적용 완료"
