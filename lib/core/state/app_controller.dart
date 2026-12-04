import 'package:flutter/foundation.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/services/ai_client.dart';
import 'package:lingox/core/services/anki_connect_client.dart';
import 'package:lingox/core/services/anki_sync_service.dart';
import 'package:lingox/core/services/maimemo_client.dart';

class AppController extends ChangeNotifier {
  final LingoRepository repository;
  final AiClient aiClient;
  final MaiMemoClient maimemoClient;
  final AnkiConnectClient ankiClient;
  late final AnkiSyncService ankiSync;

  int _currentTab = 0;
  AppSettings _settings = const AppSettings();
  bool _initialized = false;
  bool _phonePreview = false;

  AppController({
    required this.repository,
    AiClient? aiClient,
    MaiMemoClient? maimemoClient,
    AnkiConnectClient? ankiClient,
  }) : aiClient = aiClient ?? AiClient(),
       maimemoClient = maimemoClient ?? MaiMemoClient(),
       ankiClient = ankiClient ?? AnkiConnectClient() {
    ankiSync = AnkiSyncService(repository: repository, client: this.ankiClient);
  }

  int get currentTab => _currentTab;
  AppSettings get settings => _settings;
  bool get initialized => _initialized;
  bool get phonePreview => _phonePreview;

  Future<void> initialize() async {
    await repository.init();
    _settings = await repository.getSettings();
    _initialized = true;
    notifyListeners();
  }

  void setTab(int index) {
    if (_currentTab == index) return;
    _currentTab = index;
    notifyListeners();
  }

  void setPhonePreview(bool enabled) {
    if (_phonePreview == enabled) return;
    _phonePreview = enabled;
    notifyListeners();
  }

  Future<void> updateSettings(AppSettings next) async {
    _settings = await repository.updateSettings(next);
    notifyListeners();
  }
}
