const _financialRoles = {'manager', 'accountant'};
const _paymentRoles = {'manager', 'accountant', 'cashier'};

Map<String, dynamic> scopeSnapshot(
  Map<String, dynamic> snapshot,
  String? role,
) {
  final financial = role != null && _financialRoles.contains(role);
  final payments = role != null && _paymentRoles.contains(role);
  return {
    ...snapshot,
    'payments': payments ? (snapshot['payments'] ?? const <dynamic>[]) : const <dynamic>[],
    'refunds': financial ? (snapshot['refunds'] ?? const <dynamic>[]) : const <dynamic>[],
    'expenses': financial ? (snapshot['expenses'] ?? const <dynamic>[]) : const <dynamic>[],
  };
}