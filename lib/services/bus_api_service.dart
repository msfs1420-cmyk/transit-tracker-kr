import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';
import '../config/api_config.dart';
import '../models/transit_models.dart';

class BusApiService {
  List<TransitArrival> fallbackForStop(String stopId) => [
    TransitArrival(
      mode: 'BUS',
      lineOrRoute: '701',
      direction: '정류장 $stopId 연계 방면',
      stopsRemaining: 2,
      secondsRemaining: 360,
      congestion: '보통(추정)',
      rawMessage: 'API 미응답 보완 · 예정',
    ),
  ];
  Future<List<TransitArrival>> fetchSeoulBusByArsId(String arsId) async {
    final cleanId = arsId.replaceAll('-', '').padLeft(5, '0');
    final uri = Uri.parse(
      '${ApiConfig.seoulBusArrivalBase}/getStationByUid'
      '?serviceKey=${ApiConfig.dataGoKrKey}&arsId=$cleanId',
    );
    final res = await http.get(uri);
    if (res.statusCode != 200) return [];

    final doc = XmlDocument.parse(utf8.decode(res.bodyBytes));
    final items = doc.findAllElements('itemList');
    final results = <TransitArrival>[];

    for (final item in items) {
      String textOf(String tag) =>
          item.findElements(tag).isEmpty ? '' : item.findElements(tag).first.innerText.trim();
      final routeNm = textOf('rtNm');
      if (routeNm.isEmpty) continue;
      final arrmsg1 = textOf('arrmsg1');
      final reride = textOf('reride_Num1');
      results.add(TransitArrival(
        mode: 'BUS',
        lineOrRoute: routeNm,
        direction: textOf('adirection').isNotEmpty ? '${textOf('adirection')} 방면' : '운행중',
        stopsRemaining: _extractStops(arrmsg1),
        secondsRemaining: int.tryParse(textOf('traTime1')) ?? 0,
        congestion: reride == '3' ? '여유' : reride == '4' ? '보통' : reride == '5' ? '혼잡' : '정보없음',
        isLastTrain: textOf('isLast1') == '1',
        rawMessage: arrmsg1,
      ));
    }
    return results;
  }

  Future<List<TransitArrival>> fetchTagoArrivals({
    required String cityCode,
    required String nodeId,
  }) async {
    final uri = Uri.parse(
      '${ApiConfig.tagoArrivalBase}/getSttnAcctoArvlPrarngeInfoList'
      '?serviceKey=${ApiConfig.dataGoKrKey}'
      '&_type=json&cityCode=$cityCode&nodeId=$nodeId&numOfRows=30&pageNo=1',
    );
    final res = await http.get(uri);
    if (res.statusCode != 200) return [];
    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    final items = decoded['response']?['body']?['items']?['item'];
    if (items == null) return [];
    final list = items is List ? items : [items];
    return list.map((raw) {
      final m = raw as Map<String, dynamic>;
      return TransitArrival(
        mode: 'BUS',
        lineOrRoute: (m['routeno'] ?? '').toString(),
        direction: '${m['nodenm'] ?? ''} 방면',
        stopsRemaining: int.tryParse((m['arrprevstationcnt'] ?? '0').toString()) ?? 0,
        secondsRemaining: int.tryParse((m['arrtime'] ?? '0').toString()) ?? 0,
        congestion: '정보없음',
      );
    }).toList();
  }

  int _extractStops(String msg) {
    final match = RegExp(r'\[(\d+)번째\s*전\]').firstMatch(msg);
    if (match != null) return int.tryParse(match.group(1)!) ?? 0;
    if (msg.contains('전역')) return 1;
    return 0;
  }
}
