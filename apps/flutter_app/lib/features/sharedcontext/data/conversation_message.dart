/// One confirmed message in the SharedContext conversation.
class ConversationMessage {
  const ConversationMessage({
    required this.id,
    required this.text,
    required this.sender,
    required this.channel,
    required this.createdAt,
    this.confirmed = true,
  });

  final String id;
  final String text;

  /// blind_user | non_speaking_user
  final String sender;

  /// speech | text
  final String channel;
  final DateTime createdAt;
  final bool confirmed;

  Map<String, dynamic> toJson() => {
        'id': id,
        'text': text,
        'sender': sender,
        'channel': channel,
        'createdAt': createdAt.toIso8601String(),
        'confirmed': confirmed,
      };

  factory ConversationMessage.fromJson(Map<String, dynamic> json) => ConversationMessage(
        id: json['id'] as String? ?? '',
        text: json['text'] as String? ?? '',
        sender: json['sender'] as String? ?? 'blind_user',
        channel: json['channel'] as String? ?? 'text',
        createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ?? DateTime.now(),
        confirmed: json['confirmed'] as bool? ?? true,
      );
}
