import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

// A connected interface does not guarantee that the integrations are reachable.
final lectureOfflineProvider = StreamProvider.autoDispose<bool>((ref) async* {
  final connectivity = Connectivity();
  yield (await connectivity.checkConnectivity()).contains(
    ConnectivityResult.none,
  );
  yield* connectivity.onConnectivityChanged
      .map((results) => results.contains(ConnectivityResult.none))
      .distinct();
});
