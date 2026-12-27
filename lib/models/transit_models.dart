class NearbyStop {
  final String id;
  final String name;
  final double distanceMeters;
  final String mode;
  final String? cityCode;

  const NearbyStop({
    required this.id,
    required this.name,
    required this.distanceMeters,
    required this.mode,
    this.cityCode,
  });
}

class TransitArrival {
  final String mode;
  final String lineOrRoute;
  final String direction;
  final int stopsRemaining;
  final int secondsRemaining;
  final String congestion;
  final bool isExpress;
  final bool isLastTrain;
  final String rawMessage;

  const TransitArrival({
    required this.mode,
    required this.lineOrRoute,
    required this.direction,
    required this.stopsRemaining,
    required this.secondsRemaining,
    required this.congestion,
    this.isExpress = false,
    this.isLastTrain = false,
    this.rawMessage = '',
  });

  DateTime estimatedArrivalTime(DateTime base) =>
      base.add(Duration(seconds: secondsRemaining));
}
