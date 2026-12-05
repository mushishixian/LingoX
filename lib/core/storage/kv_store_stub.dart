Future<void> initKvStore() async {}

final Map<String, String> _mem = {};

String? readKv(String key) => _mem[key];

void writeKv(String key, String value) {
  _mem[key] = value;
}
