import 'saved_sessions.dart';

/// Device-only credentials, isolated by project, human owner and bot.
/// Tokens never enter preferences, chat transcripts or the public repository.
class BotCredentials {
  final CredentialVault vault;
  final String prefix;
  BotCredentials(this.vault, String projectUrl, int owner)
    : prefix = 'pingr.bot.v1.${Uri.parse(projectUrl).host}.$owner';

  Future<String?> read(int bot) => vault.read('$prefix.$bot');
  Future<void> save(int bot, String token) {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(token)) {
      throw const FormatException('Токен должен содержать 64 символа 0–9, a–f');
    }
    return vault.write('$prefix.$bot', token);
  }
}
