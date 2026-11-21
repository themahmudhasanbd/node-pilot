/// Build-time configuration for the WebSocket ⇄ TCP bridge that carries raw
/// SSH bytes between the browser and the VPS (browsers cannot open raw TCP).
///
/// Injected at build time, e.g.:
///   flutter build web --dart-define=NP_WS_URL=https://www.thundernexus.com/ws-ssh/ \
///                     --dart-define=NP_WS_TOKEN=SECRET
class BridgeConfig {
  static const String wsUrl = String.fromEnvironment(
    'NP_WS_URL',
    defaultValue: 'https://www.thundernexus.com/ws-ssh/',
  );

  static const String token = String.fromEnvironment('NP_WS_TOKEN', defaultValue: '');
}
