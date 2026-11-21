/// Fallback for exotic platforms: probes always fail.
Future<String?> lookupHost(String host) async => null;

Future<int?> probeTcp(String host, int port, Duration timeout) async => null;
