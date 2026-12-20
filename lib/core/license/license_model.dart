class LicenseData {
  final String customerName;
  final int maxUsers;
  final int maxDevices;
  final String plan;
  final List<String> features;

  /// تاريخ إصدار الترخيص (من التوقيع). مش موجود للديمو المحلي.
  final DateTime? issuedAt;

  /// تاريخ انتهاء الترخيص المطلق (null = دائم، أو ديمو محلي).
  final DateTime? expiresAt;

  /// محفوظ للعرض فقط. القيمة الحقيقية تُحسب من expiresAt.
  /// null = lifetime أو ديمو محلي بدون expiresAt.
  final int? totalDays;

  const LicenseData({
    required this.customerName,
    required this.maxUsers,
    required this.maxDevices,
    this.plan = 'custom',
    this.features = const [],
    this.issuedAt,
    this.expiresAt,
    this.totalDays,
  });

  String get planLabelKey => 'plan_$plan';

  /// الأيام المتبقية من الآن. null = دائم/غير محدد.
  int? get computedRemainingDays {
    if (expiresAt == null) return null;
    final diff = expiresAt!.difference(DateTime.now()).inDays;
    return diff < 0 ? 0 : diff;
  }

  bool get isExpired {
    if (expiresAt == null) return false;
    return DateTime.now().isAfter(expiresAt!);
  }

  bool get isLifetime => expiresAt == null && plan == 'lifetime';

  Map<String, dynamic> toJson() => {
    'customerName': customerName,
    'maxUsers': maxUsers,
    'maxDevices': maxDevices,
    'plan': plan,
    'features': features,
    'issuedAt': issuedAt?.toIso8601String(),
    'expiresAt': expiresAt?.toIso8601String(),
    'totalDays': totalDays,
  };

  factory LicenseData.fromJson(Map<String, dynamic> json) => LicenseData(
    customerName: json['customerName'] as String,
    maxUsers: json['maxUsers'] as int,
    maxDevices: json['maxDevices'] as int,
    plan: (json['plan'] as String?) ?? 'custom',
    features: List<String>.from(json['features'] ?? []),
    issuedAt: json['issuedAt'] != null
      ? DateTime.tryParse(json['issuedAt'] as String)
      : null,
    expiresAt: json['expiresAt'] != null
      ? DateTime.tryParse(json['expiresAt'] as String)
      : null,
    totalDays: json['totalDays'] as int?,
  );
}

class LicenseCheckResult {
  final bool isValid;
  final String messageKey;
  final int? remainingDays;

  const LicenseCheckResult(this.isValid, this.messageKey, {this.remainingDays});
}
