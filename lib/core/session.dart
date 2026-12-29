import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

final wsClientProvider = Provider<dynamic>((ref) => null);
final currentUserIdProvider = StateProvider<String?>((ref) => null);
final currentUserRoleProvider = StateProvider<String?>((ref) => null);
