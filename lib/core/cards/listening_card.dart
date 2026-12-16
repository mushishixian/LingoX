import 'package:lingox/core/models/models.dart';

const String kListeningTag = '听力';
const String kListeningAudioTagPrefix = 'audio:';

bool isListeningCard(StudyCard card) => card.tags.contains(kListeningTag);

/// Returns the local audio basename attached to [card], or null if missing or
/// unsafe.
String? listeningAudioFileName(StudyCard card) {
  for (final tag in card.tags) {
    if (!tag.startsWith(kListeningAudioTagPrefix)) continue;
    final name = tag.substring(kListeningAudioTagPrefix.length).trim();
    if (name.isEmpty ||
        name.contains('/') ||
        name.contains('\\') ||
        name.contains('..')) {
      return null;
    }
    return name;
  }
  return null;
}

String listeningAudioTag(String fileName) => '$kListeningAudioTagPrefix$fileName';
