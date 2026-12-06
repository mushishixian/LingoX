import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/features/capture/capture_card.dart';

/// No inbox on web: the capture popup only exists on Android.
Future<void> appendCaptureInbox(
  CaptureCardDraft draft, {
  String? dirPath,
}) async {}

/// No inbox on web: nothing to import.
Future<int> importCaptureInbox(
  LingoRepository repo, {
  String? dirPath,
  bool force = false,
}) async => 0;
