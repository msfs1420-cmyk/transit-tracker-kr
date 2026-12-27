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
      case '1075': return '수인분당선';
      case '1077': return '신분당선';
      case '1092': return '우이신설선';
      case '1093': return '서해선';
      case '1094': return 'GTX-A';
      default: return subwayId.isEmpty ? '지하철' : '${subwayId}호선';
    }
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
          congestion: '정보없음',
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
