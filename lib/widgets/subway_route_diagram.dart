import 'package:flutter/material.dart';

class SubwayRouteDiagram extends StatelessWidget {
  final String fromStation;
  final String toStation;
  final List<String> fromLines;
  final List<String> toLines;
  final String summaryText;

  const SubwayRouteDiagram({
    super.key,
    required this.fromStation,
    required this.toStation,
    required this.fromLines,
    required this.toLines,
    required this.summaryText,
  });

  Color _lineColor(String line) {
    if (line.contains('1호선')) return const Color(0xFF0052A4);
    if (line.contains('2호선')) return const Color(0xFF00A84D);
    if (line.contains('3호선')) return const Color(0xFFEF7C1C);
    if (line.contains('4호선')) return const Color(0xFF00A5DE);
    if (line.contains('5호선')) return const Color(0xFF996CAC);
    if (line.contains('6호선')) return const Color(0xFFCD7C2F);
    if (line.contains('7호선')) return const Color(0xFF747F00);
    if (line.contains('8호선')) return const Color(0xFFE6186C);
    if (line.contains('9호선')) return const Color(0xFFBDB092);
    if (line.contains('경의중앙')) return const Color(0xFF77C4A3);
    if (line.contains('공항철도')) return const Color(0xFF0090D2);
    if (line.contains('GTX-A')) return const Color(0xFF9A6292);
    return const Color(0xFF6B7280);
  }

  @override
  Widget build(BuildContext context) {
    final common = fromLines.toSet().intersection(toLines.toSet()).toList();
    final primaryLine = common.isNotEmpty
        ? common.first
        : (toLines.isNotEmpty ? toLines.first : (fromLines.isNotEmpty ? fromLines.first : '노선 확인'));
    final color = _lineColor(primaryLine);

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: color.withValues(alpha: 0.35), width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  primaryLine,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    fontSize: 12,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  summaryText,
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              _stationNode(fromStation.isEmpty ? '출발역' : fromStation, color, isStart: true),
              Expanded(
                child: Column(
                  children: [
                    Container(height: 6, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(999))),
                    const SizedBox(height: 6),
                    Text(
                      common.isNotEmpty ? '직통 연결' : '환승/지선 경로 확인',
                      style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 11.5),
                    ),
                  ],
                ),
              ),
              _stationNode(toStation.isEmpty ? '도착역' : toStation, color, isStart: false),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              ...fromLines.map((l) => _chip('출발 $l', _lineColor(l))),
              ...toLines.map((l) => _chip('도착 $l', _lineColor(l))),
            ],
          ),
        ],
      ),
    );
  }

  Widget _stationNode(String name, Color color, {required bool isStart}) {
    return Column(
      children: [
        Container(
          width: 22,
          height: 22,
          decoration: BoxDecoration(
            color: Colors.white,
            shape: BoxShape.circle,
            border: Border.all(color: color, width: 5),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          name,
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
        ),
        Text(
          isStart ? '출발' : '도착',
          style: const TextStyle(fontSize: 11, color: Color(0xFF6B7280)),
        ),
      ],
    );
  }

  Widget _chip(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        label,
        style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 11),
      ),
    );
  }
}
