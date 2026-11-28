/// One confirmed message in the SharedContext conversation.
class ConversationMessage {
  const ConversationMessage({
    required this.id,
    required this.text,
    required this.sender,
    required this.channel,
    required this.createdAt,
    this.confirmed = true,
    String? provenance,
    this.edited = false,
  }) : provenance = provenance ??
            (channel == 'speech'
                ? 'speech'
                : channel == 'isl'
                    ? 'isl_confirmed'
                    : channel == 'asl'
                        ? 'asl_confirmed'
                        : 'typed');

  final String id;
  final String text;

  /// blind_user | non_speaking_user
  final String sender;

  /// speech | text | isl | asl
  final String channel;
  final DateTime createdAt;
  final bool confirmed;

  /// typed | speech | isl_confirmed | asl_confirmed
  final String provenance;
  final bool edited;

  String get provenanceLabel => switch (provenance) {
        'speech' => 'Speech transcript',
        'isl_translated' => 'ISL Translation',
        'isl_user_edited' => 'User-Edited ISL',
        'isl_confirmed' => 'Confirmed ISL',
        'asl_confirmed' => 'Confirmed ASL',
        _ => 'Typed',
      };

  ConversationMessage copyWith({
    String? id,
    String? text,
    String? sender,
    String? channel,
    DateTime? createdAt,
    bool? confirmed,
    String? provenance,
    bool? edited,
  }) {
    return ConversationMessage(
      id: id ?? this.id,
      text: text ?? this.text,
      sender: sender ?? this.sender,
      channel: channel ?? this.channel,
      createdAt: createdAt ?? this.createdAt,
      confirmed: confirmed ?? this.confirmed,
      provenance: provenance ?? this.provenance,
      edited: edited ?? this.edited,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'text': text,
        'sender': sender,
        'channel': channel,
        'createdAt': createdAt.toIso8601String(),
        'confirmed': confirmed,
        'provenance': provenance,
        'edited': edited,
      };

  factory ConversationMessage.fromJson(Map<String, dynamic> json) {
    final channel = json['channel'] as String? ?? 'text';
    return ConversationMessage(
      id: json['id'] as String? ?? '',
      text: json['text'] as String? ?? '',
      sender: json['sender'] as String? ?? 'blind_user',
      channel: channel,
      createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ?? DateTime.now(),
      confirmed: json['confirmed'] as bool? ?? true,
      provenance: json['provenance'] as String? ??
          switch (channel) {
            'speech' => 'speech',
            'isl' => 'isl_confirmed',
            'asl' => 'asl_confirmed',
            _ => 'typed',
          },
      edited: json['edited'] as bool? ?? false,
    );
  }
}
