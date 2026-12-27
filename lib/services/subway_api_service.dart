import 'dart:convert';
import 'package:http/http.dart' as http;
import '../config/api_config.dart';
import '../models/transit_models.dart';

class SubwayApiService {
  final Map<String, DateTime> _lastFetch = {};
  final Map<String, List<TransitArrival>> _cache = {};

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
      '${ApiConfig.seoulSubwayArrivalBase}/${ApiConfig.seoulSubwayKey}/json/realtimeStationArrival/0/20/$encoded',
    );

    final res = await http.get(url).timeout(const Duration(seconds: 12));
    if (res.statusCode != 200) {
      throw Exception('지하철 HTTP ${res.statusCode}');
    }

    final data = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    final list = (data['realtimeArrivalList'] as List<dynamic>? ?? []);

    final parsed = list.map((item) {
      final m = item as Map<String, dynamic>;
      final btrainMsg = (m['btrainSttus'] ?? '').toString();
      final arvlMsg2 = (m['arvlMsg2'] ?? '').toString();
      final sec = int.tryParse((m['barvlDt'] ?? '0').toString()) ?? 0;

      return TransitArrival(
        mode: 'SUBWAY',
        lineOrRoute: (m['subwayId'] ?? '').toString(),
        direction: (m['trainLineNm'] ?? m['bstatnNm'] ?? '').toString(),
        stopsRemaining: _extractStops(arvlMsg2),
        secondsRemaining: sec,
        congestion: '정보없음',
        isExpress: btrainMsg.contains('급행') || arvlMsg2.contains('급행'),
        isLastTrain: (m['lstTrainYn'] ?? '0').toString() == '1',
        rawMessage: arvlMsg2,
      );
    }).toList();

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
