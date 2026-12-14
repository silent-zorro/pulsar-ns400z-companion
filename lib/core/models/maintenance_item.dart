class MaintenanceItem {
  final String id;
  final String name;
  final double intervalKm;
  final double lastServiceOdometerKm;
  final DateTime? lastServiceDate;
  final int? intervalDays;

  const MaintenanceItem({
    required this.id,
    required this.name,
    required this.intervalKm,
    required this.lastServiceOdometerKm,
    this.lastServiceDate,
    this.intervalDays,
  });

  double dueAtOdometerKm() => lastServiceOdometerKm + intervalKm;

  double remainingKm(double currentOdometerKm) =>
      dueAtOdometerKm() - currentOdometerKm;

  bool isOverdue(double currentOdometerKm) =>
      remainingKm(currentOdometerKm) <= 0;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'intervalKm': intervalKm,
        'lastServiceOdometerKm': lastServiceOdometerKm,
        'lastServiceDate': lastServiceDate?.toIso8601String(),
        'intervalDays': intervalDays,
      };

  factory MaintenanceItem.fromJson(Map<String, dynamic> json) {
    return MaintenanceItem(
      id: json['id'] as String,
      name: json['name'] as String,
      intervalKm: (json['intervalKm'] as num).toDouble(),
      lastServiceOdometerKm: (json['lastServiceOdometerKm'] as num).toDouble(),
      lastServiceDate: json['lastServiceDate'] != null
          ? DateTime.parse(json['lastServiceDate'] as String)
          : null,
      intervalDays: json['intervalDays'] as int?,
    );
  }

  MaintenanceItem copyWith({
    double? lastServiceOdometerKm,
    DateTime? lastServiceDate,
  }) {
    return MaintenanceItem(
      id: id,
      name: name,
      intervalKm: intervalKm,
      lastServiceOdometerKm: lastServiceOdometerKm ?? this.lastServiceOdometerKm,
      lastServiceDate: lastServiceDate ?? this.lastServiceDate,
      intervalDays: intervalDays,
    );
  }
}
