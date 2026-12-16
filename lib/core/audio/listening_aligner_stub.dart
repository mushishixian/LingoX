import 'package:flutter/foundation.dart';

class ListeningAligner {
  ListeningAligner._();

  static final ListeningAligner instance = ListeningAligner._();

  final ValueNotifier<int> changes = ValueNotifier<int>(0);

  bool get isInstalled => false;
  bool get downloading => false;
  double get progress => 0;
  String? get error => null;

  Future<bool> downloadModel() async => false;

  Future<void> deleteModel() async {}

  Future<Uint8List?> alignAndTrimWav(
    Uint8List wavBytes,
    String subtitle, {
    double fadeSec = 0.15,
  }) async => null;
}
