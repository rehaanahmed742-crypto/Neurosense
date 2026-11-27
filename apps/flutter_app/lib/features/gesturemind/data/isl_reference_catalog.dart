/// Supported sign language reference catalogs.
enum SignLanguageCatalog {
  isl('ISL'),
  asl('ASL');

  const SignLanguageCatalog(this.label);
  final String label;
}

/// Categories in an offline sign language reference catalog.
enum IslCategory {
  alphabet('Alphabet A–Z'),
  numbers('Numbers 0–9'),
  vocabulary('Common Vocabulary');

  const IslCategory(this.displayName);
  final String displayName;
}

/// Whether a sign primarily uses one hand or two hands in standard ISL.
enum IslHandedness {
  oneHand('1-hand'),
  twoHand('2-hand');

  const IslHandedness(this.label);
  final String label;
}

/// Outcome type for Text/Speech-to-ISL reference lookup.
enum LookupKind { dictionaryMatch, fingerspellingFallback, missing }

/// A single offline ISL reference sign entry.
class IslSignEntry {
  const IslSignEntry({
    required this.id,
    required this.label,
    required this.category,
    required this.handedness,
    required this.isDynamic,
    required this.guidance,
    this.keywords = const [],
    this.variantNote,
  });

  final String id;
  final String label;
  final IslCategory category;
  final IslHandedness handedness;
  final bool isDynamic;
  final String guidance;
  final List<String> keywords;
  final String? variantNote;

  String get motionLabel => isDynamic ? 'Dynamic' : 'Static';
}

/// A single character tile produced by fingerspelling fallback.
class FingerspellingTile {
  const FingerspellingTile({
    required this.character,
    required this.entry,
  });

  final String character;
  final IslSignEntry? entry;
}

/// Result of looking up a word, letter, number, or phrase in [IslReferenceCatalog].
class LookupOutcome {
  const LookupOutcome({
    required this.query,
    required this.kind,
    required this.matches,
    required this.fingerspelling,
    required this.modeLabel,
    required this.disclaimer,
  });

  final String query;
  final LookupKind kind;
  final List<IslSignEntry> matches;
  final List<FingerspellingTile> fingerspelling;
  final String modeLabel;
  final String disclaimer;
}

/// Verified offline catalog for ISL Alphabet A–Z, Numbers 0–9, and Common ISL Vocabulary.
///
/// Explicitly separates **Dictionary Lookup** and **Fingerspelling** from
/// **Full ISL Grammar Translation**, which is not available in this build.
abstract final class IslReferenceCatalog {
  static const String dictionaryModeLabel = 'Dictionary Lookup';
  static const String fingerspellingModeLabel = 'Fingerspelling';
  static const String grammarUnavailableLabel =
      'Full ISL Grammar Translation: Not available';
  static const String grammarDisclaimer =
      'Full ISL Grammar Translation is not available — this offline reference '
      'provides Dictionary Lookup and A–Z Fingerspelling guidance only and never '
      'silently substitutes English word order or generates fake hand poses.';

  static const List<IslSignEntry> allEntries = [
    // -------------------------------------------------------------------------
    // ISL Alphabet A–Z (predominantly 2-handed in standard ISL; C/L/O/U/V
    // are 1-handed, while J and Z require dynamic motion).
    // -------------------------------------------------------------------------
    IslSignEntry(
      id: 'alpha_a',
      label: 'A',
      category: IslCategory.alphabet,
      handedness: IslHandedness.twoHand,
      isDynamic: false,
      guidance:
          '2-hand static sign: Touch the tips of both thumbs together upright '
          'with fingers lightly curled to form the letter A.',
      keywords: ['a', 'letter a'],
    ),
    IslSignEntry(
      id: 'alpha_b',
      label: 'B',
      category: IslCategory.alphabet,
      handedness: IslHandedness.twoHand,
      isDynamic: false,
      guidance:
          '2-hand static sign: Curve thumbs and index fingers of both hands into '
          'two closed loops and place them side by side like the bowls of a B.',
      keywords: ['b', 'letter b'],
    ),
    IslSignEntry(
      id: 'alpha_c',
      label: 'C',
      category: IslCategory.alphabet,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Curve the dominant hand’s thumb and fingers into '
          'an open C shape facing sideways.',
      keywords: ['c', 'letter c'],
    ),
    IslSignEntry(
      id: 'alpha_d',
      label: 'D',
      category: IslCategory.alphabet,
      handedness: IslHandedness.twoHand,
      isDynamic: false,
      guidance:
          '2-hand static sign: Hold the non-dominant index finger upright while '
          'the dominant thumb and index finger curve against it to close the D.',
      keywords: ['d', 'letter d'],
    ),
    IslSignEntry(
      id: 'alpha_e',
      label: 'E',
      category: IslCategory.alphabet,
      handedness: IslHandedness.twoHand,
      isDynamic: false,
      guidance:
          '2-hand static sign: Extend the dominant index finger toward the '
          'upturned open index finger of the non-dominant hand (touching tips).',
      keywords: ['e', 'letter e'],
      variantNote: 'Some regional ISL schools use a 2-hand curved fingertip touch.',
    ),
    IslSignEntry(
      id: 'alpha_f',
      label: 'F',
      category: IslCategory.alphabet,
      handedness: IslHandedness.twoHand,
      isDynamic: false,
      guidance:
          '2-hand static sign: Extend index and middle fingers of both hands '
          'together and cross the dominant pair perpendicularly over the base pair.',
      keywords: ['f', 'letter f'],
    ),
    IslSignEntry(
      id: 'alpha_g',
      label: 'G',
      category: IslCategory.alphabet,
      handedness: IslHandedness.twoHand,
      isDynamic: false,
      guidance:
          '2-hand static sign: Make two loose fists and stack the dominant fist '
          'directly on top of the non-dominant fist.',
      keywords: ['g', 'letter g'],
    ),
    IslSignEntry(
      id: 'alpha_h',
      label: 'H',
      category: IslCategory.alphabet,
      handedness: IslHandedness.twoHand,
      isDynamic: false,
      guidance:
          '2-hand static/contact sign: Rest the flat dominant palm across the '
          'upturned flat non-dominant palm.',
      keywords: ['h', 'letter h'],
    ),
    IslSignEntry(
      id: 'alpha_i',
      label: 'I',
      category: IslCategory.alphabet,
      handedness: IslHandedness.twoHand,
      isDynamic: false,
      guidance:
          '2-hand static sign: Point the dominant index finger to the tip of the '
          'middle finger on the open non-dominant hand.',
      keywords: ['i', 'letter i'],
      variantNote: 'Single-hand ISL variants extend the pinky finger upward.',
    ),
    IslSignEntry(
      id: 'alpha_j',
      label: 'J',
      category: IslCategory.alphabet,
      handedness: IslHandedness.twoHand,
      isDynamic: true,
      guidance:
          '2-hand dynamic sign: Trace a curved J hook down the non-dominant '
          'palm and thumb using the dominant index finger.',
      keywords: ['j', 'letter j'],
      variantNote: 'Dynamic motion sign — requires temporal movement, not a static pose.',
    ),
    IslSignEntry(
      id: 'alpha_k',
      label: 'K',
      category: IslCategory.alphabet,
      handedness: IslHandedness.twoHand,
      isDynamic: false,
      guidance:
          '2-hand static sign: Hold the non-dominant index finger upright and '
          'hook the bent dominant index knuckle against its midpoint.',
      keywords: ['k', 'letter k'],
    ),
    IslSignEntry(
      id: 'alpha_l',
      label: 'L',
      category: IslCategory.alphabet,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Extend the thumb horizontally and index finger '
          'vertically at a 90-degree L angle, other fingers curled.',
      keywords: ['l', 'letter l'],
    ),
    IslSignEntry(
      id: 'alpha_m',
      label: 'M',
      category: IslCategory.alphabet,
      handedness: IslHandedness.twoHand,
      isDynamic: false,
      guidance:
          '2-hand static sign: Place three extended fingers (index, middle, '
          'ring) of the dominant hand flat across the non-dominant palm.',
      keywords: ['m', 'letter m'],
    ),
    IslSignEntry(
      id: 'alpha_n',
      label: 'N',
      category: IslCategory.alphabet,
      handedness: IslHandedness.twoHand,
      isDynamic: false,
      guidance:
          '2-hand static sign: Place two extended fingers (index and middle) of '
          'the dominant hand flat across the non-dominant palm.',
      keywords: ['n', 'letter n'],
    ),
    IslSignEntry(
      id: 'alpha_o',
      label: 'O',
      category: IslCategory.alphabet,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Touch all fingertips to the thumb tip to form a '
          'closed circular O shape.',
      keywords: ['o', 'letter o'],
    ),
    IslSignEntry(
      id: 'alpha_p',
      label: 'P',
      category: IslCategory.alphabet,
      handedness: IslHandedness.twoHand,
      isDynamic: false,
      guidance:
          '2-hand static sign: Hold the non-dominant index finger upright and '
          'touch the dominant thumb and index loop to its upper tip.',
      keywords: ['p', 'letter p'],
    ),
    IslSignEntry(
      id: 'alpha_q',
      label: 'Q',
      category: IslCategory.alphabet,
      handedness: IslHandedness.twoHand,
      isDynamic: false,
      guidance:
          '2-hand static sign: Form a closed O with the non-dominant thumb and '
          'index finger, and hook the dominant index finger through its base.',
      keywords: ['q', 'letter q'],
    ),
    IslSignEntry(
      id: 'alpha_r',
      label: 'R',
      category: IslCategory.alphabet,
      handedness: IslHandedness.twoHand,
      isDynamic: false,
      guidance:
          '2-hand static sign: Curve the dominant index finger slightly and rest '
          'it across the flat upturned non-dominant palm.',
      keywords: ['r', 'letter r'],
    ),
    IslSignEntry(
      id: 'alpha_s',
      label: 'S',
      category: IslCategory.alphabet,
      handedness: IslHandedness.twoHand,
      isDynamic: false,
      guidance:
          '2-hand static sign: Interlock the curved pinky fingers of both hands '
          'in an S-link shape.',
      keywords: ['s', 'letter s'],
    ),
    IslSignEntry(
      id: 'alpha_t',
      label: 'T',
      category: IslCategory.alphabet,
      handedness: IslHandedness.twoHand,
      isDynamic: false,
      guidance:
          '2-hand static sign: Touch the dominant index fingertip perpendicular '
          'to the edge of the flat non-dominant palm, forming a T.',
      keywords: ['t', 'letter t'],
    ),
    IslSignEntry(
      id: 'alpha_u',
      label: 'U',
      category: IslCategory.alphabet,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Hold the thumb and index (or index and pinky) '
          'curved upward in a U arc, or index+middle raised together.',
      keywords: ['u', 'letter u'],
      variantNote: 'Both 1-hand curved U and 2-hand palm-point U appear in ISL.',
    ),
    IslSignEntry(
      id: 'alpha_v',
      label: 'V',
      category: IslCategory.alphabet,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Raise and separate the index and middle fingers in '
          'a clear V shape with remaining fingers curled.',
      keywords: ['v', 'letter v'],
    ),
    IslSignEntry(
      id: 'alpha_w',
      label: 'W',
      category: IslCategory.alphabet,
      handedness: IslHandedness.twoHand,
      isDynamic: false,
      guidance:
          '2-hand static sign: Interlace the open fingers of both hands together '
          'angled upward in a W formation.',
      keywords: ['w', 'letter w'],
    ),
    IslSignEntry(
      id: 'alpha_x',
      label: 'X',
      category: IslCategory.alphabet,
      handedness: IslHandedness.twoHand,
      isDynamic: false,
      guidance:
          '2-hand static sign: Cross both extended index fingers at their '
          'midpoints to form an X.',
      keywords: ['x', 'letter x'],
    ),
    IslSignEntry(
      id: 'alpha_y',
      label: 'Y',
      category: IslCategory.alphabet,
      handedness: IslHandedness.twoHand,
      isDynamic: false,
      guidance:
          '2-hand static sign: Spread the non-dominant thumb and index finger in '
          'a V, and place the dominant index finger at the base to form a Y.',
      keywords: ['y', 'letter y'],
    ),
    IslSignEntry(
      id: 'alpha_z',
      label: 'Z',
      category: IslCategory.alphabet,
      handedness: IslHandedness.twoHand,
      isDynamic: true,
      guidance:
          '2-hand dynamic sign: Angle the flat dominant hand at the wrist/palm '
          'of the non-dominant hand or trace a Z path in front of the chest.',
      keywords: ['z', 'letter z'],
      variantNote: 'Dynamic motion sign — requires temporal movement, not a static pose.',
    ),

    // -------------------------------------------------------------------------
    // ISL Numbers 0–9
    // -------------------------------------------------------------------------
    IslSignEntry(
      id: 'num_0',
      label: '0',
      category: IslCategory.numbers,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Form a closed circular O by touching all '
          'fingertips to the thumb tip.',
      keywords: ['0', 'zero'],
    ),
    IslSignEntry(
      id: 'num_1',
      label: '1',
      category: IslCategory.numbers,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Raise only the index finger upright, palm facing '
          'forward or inward.',
      keywords: ['1', 'one'],
    ),
    IslSignEntry(
      id: 'num_2',
      label: '2',
      category: IslCategory.numbers,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Raise the index and middle fingers separated in a '
          'V shape.',
      keywords: ['2', 'two'],
    ),
    IslSignEntry(
      id: 'num_3',
      label: '3',
      category: IslCategory.numbers,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Extend the index, middle, and ring fingers upward '
          '(or thumb, index, middle in regional counting).',
      keywords: ['3', 'three'],
    ),
    IslSignEntry(
      id: 'num_4',
      label: '4',
      category: IslCategory.numbers,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Extend all four fingers upward with the thumb '
          'tucked across the palm.',
      keywords: ['4', 'four'],
    ),
    IslSignEntry(
      id: 'num_5',
      label: '5',
      category: IslCategory.numbers,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Open all five fingers and thumb spread apart.',
      keywords: ['5', 'five'],
    ),
    IslSignEntry(
      id: 'num_6',
      label: '6',
      category: IslCategory.numbers,
      handedness: IslHandedness.twoHand,
      isDynamic: false,
      guidance:
          '2-hand static sign: Show 5 open fingers on one hand and 1 raised '
          'index finger on the other hand (regional 1-hand pinky-thumb touch also exists).',
      keywords: ['6', 'six'],
    ),
    IslSignEntry(
      id: 'num_7',
      label: '7',
      category: IslCategory.numbers,
      handedness: IslHandedness.twoHand,
      isDynamic: false,
      guidance:
          '2-hand static sign: Show 5 open fingers on one hand and 2 raised '
          'fingers on the other hand.',
      keywords: ['7', 'seven'],
    ),
    IslSignEntry(
      id: 'num_8',
      label: '8',
      category: IslCategory.numbers,
      handedness: IslHandedness.twoHand,
      isDynamic: false,
      guidance:
          '2-hand static sign: Show 5 open fingers on one hand and 3 raised '
          'fingers on the other hand.',
      keywords: ['8', 'eight'],
    ),
    IslSignEntry(
      id: 'num_9',
      label: '9',
      category: IslCategory.numbers,
      handedness: IslHandedness.twoHand,
      isDynamic: false,
      guidance:
          '2-hand static sign: Show 5 open fingers on one hand and 4 raised '
          'fingers on the other hand.',
      keywords: ['9', 'nine'],
    ),

    // -------------------------------------------------------------------------
    // Common ISL Vocabulary
    // -------------------------------------------------------------------------
    IslSignEntry(
      id: 'vocab_hello',
      label: 'Hello / Namaste',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.twoHand,
      isDynamic: true,
      guidance:
          '2-hand greeting: Bring both flat palms together in front of the '
          'chest (Namaste) with a slight nod, or wave an open hand outward for Hello.',
      keywords: ['hello', 'namaste', 'hi', 'greetings'],
    ),
    IslSignEntry(
      id: 'vocab_thank_you',
      label: 'Thank you',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.oneHand,
      isDynamic: true,
      guidance:
          '1-hand dynamic sign: Touch the fingertips of the flat dominant hand '
          'to the chin or forehead and move the hand smoothly forward toward the listener.',
      keywords: ['thank you', 'thanks', 'thank', 'dhanyavaad'],
    ),
    IslSignEntry(
      id: 'vocab_help',
      label: 'Help',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.twoHand,
      isDynamic: true,
      guidance:
          '2-hand dynamic sign: Place a closed thumbs-up fist on top of the '
          'open upturned non-dominant palm and lift both hands upward together.',
      keywords: ['help', 'assist', 'aid', 'support'],
    ),
    IslSignEntry(
      id: 'vocab_water',
      label: 'Water',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.oneHand,
      isDynamic: true,
      guidance:
          '1-hand dynamic sign: Tap the chin gently with the thumb tip of an '
          'open or curled drinking-cup hand, or bring a cupped hand toward the mouth.',
      keywords: ['water', 'paani', 'drink', 'thirsty'],
    ),
    IslSignEntry(
      id: 'vocab_yes',
      label: 'Yes',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.oneHand,
      isDynamic: true,
      guidance:
          '1-hand dynamic sign: Form a closed fist (or nod the raised hand) and '
          'nod it forward from the wrist, paired with a clear head nod.',
      keywords: ['yes', 'haan', 'agree', 'ok'],
    ),
    IslSignEntry(
      id: 'vocab_no',
      label: 'No',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.oneHand,
      isDynamic: true,
      guidance:
          '1-hand dynamic sign: Wave the open hand or raised index finger side '
          'to side while shaking the head gently.',
      keywords: ['no', 'nahi', 'not', 'decline'],
    ),
    IslSignEntry(
      id: 'vocab_please',
      label: 'Please',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.oneHand,
      isDynamic: true,
      guidance:
          '1-hand dynamic sign: Place the flat open palm over the center of '
          'the chest and rub in a gentle circular motion.',
      keywords: ['please', 'kindly', 'request'],
    ),
    IslSignEntry(
      id: 'vocab_sorry',
      label: 'Sorry',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.oneHand,
      isDynamic: true,
      guidance:
          '1-hand dynamic sign: Place a closed fist (or flat hand) on the chest '
          'and move it in a small circle, or hold the ear lobe gently in regional ISL.',
      keywords: ['sorry', 'apologize', 'excuse me'],
    ),
    IslSignEntry(
      id: 'vocab_home',
      label: 'Home',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.twoHand,
      isDynamic: false,
      guidance:
          '2-hand static sign: Touch the fingertips of both flat hands together '
          'at an upward angle above chest height to form a peaked roof shape.',
      keywords: ['home', 'house', 'ghar'],
    ),
    IslSignEntry(
      id: 'vocab_hospital',
      label: 'Hospital',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.oneHand,
      isDynamic: true,
      guidance:
          '1-hand (or 2-hand cross) dynamic sign: Trace a medical cross on the '
          'upper arm with two fingers, or cross both index fingers over the chest.',
      keywords: ['hospital', 'clinic', 'doctor', 'medical', 'emergency'],
    ),
    IslSignEntry(
      id: 'vocab_food',
      label: 'Food',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.oneHand,
      isDynamic: true,
      guidance:
          '1-hand dynamic sign: Gather all fingertips together toward the thumb '
          'and bring them repeatedly toward the mouth.',
      keywords: ['food', 'eat', 'meal', 'hungry', 'khana'],
    ),
    IslSignEntry(
      id: 'vocab_stop',
      label: 'Stop',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.twoHand,
      isDynamic: true,
      guidance:
          '2-hand (or 1-hand) dynamic sign: Bring the edge of the flat dominant '
          'hand down crisply onto the upturned non-dominant palm (or raise open palm forward).',
      keywords: ['stop', 'halt', 'wait', 'pause'],
    ),
  ];

  static List<IslSignEntry> byCategory(IslCategory category) =>
      SignCatalogHelper.byCategory(allEntries, category);

  static List<IslSignEntry> get alphabet => byCategory(IslCategory.alphabet);
  static List<IslSignEntry> get numbers => byCategory(IslCategory.numbers);
  static List<IslSignEntry> get vocabulary => byCategory(IslCategory.vocabulary);

  /// Searches entries by label, keywords, or guidance text.
  static List<IslSignEntry> search(String query, {IslCategory? category}) =>
      SignCatalogHelper.search(allEntries, query, category: category);

  /// Returns an exact label or keyword match, or `null`.
  static IslSignEntry? findExact(String query) =>
      SignCatalogHelper.findExact(allEntries, query);

  /// Generates A–Z / 0–9 fingerspelling tiles for alphanumeric characters in [text].
  static List<FingerspellingTile> fingerspell(String text) =>
      SignCatalogHelper.fingerspell(allEntries, text);

  /// Resolves a word, letter, number, or phrase via Dictionary Lookup first,
  /// optionally falling back to A–Z / 0–9 Fingerspelling when missing from the
  /// dictionary. Never performs full ISL grammar translation.
  static LookupOutcome lookup(
    String rawQuery, {
    bool allowFingerspellingFallback = true,
  }) =>
      SignCatalogHelper.lookup(
        allEntries,
        rawQuery,
        disclaimer: grammarDisclaimer,
        allowFingerspellingFallback: allowFingerspellingFallback,
      );
}

/// Shared search, exact-match, fingerspelling, and lookup helpers reused by
/// both [IslReferenceCatalog] and [AslReferenceCatalog].
abstract final class SignCatalogHelper {
  static const String dictionaryModeLabel = 'Dictionary Lookup';
  static const String fingerspellingModeLabel = 'Fingerspelling';

  /// Filters [entries] to those matching [category].
  static List<IslSignEntry> byCategory(
    List<IslSignEntry> entries,
    IslCategory category,
  ) =>
      entries
          .where((entry) => entry.category == category)
          .toList(growable: false);

  /// Searches [entries] by label, keywords, or guidance text.
  static List<IslSignEntry> search(
    List<IslSignEntry> entries,
    String query, {
    IslCategory? category,
  }) {
    final normalized = query.trim().toLowerCase();
    final pool = category == null ? entries : byCategory(entries, category);
    if (normalized.isEmpty) return pool;

    final exact = <IslSignEntry>[];
    final prefix = <IslSignEntry>[];
    final partial = <IslSignEntry>[];

    for (final entry in pool) {
      final lowerLabel = entry.label.toLowerCase();
      final lowerKeywords = entry.keywords;
      if (lowerLabel == normalized || lowerKeywords.contains(normalized)) {
        exact.add(entry);
      } else if (lowerLabel.startsWith(normalized) ||
          lowerKeywords.any((k) => k.startsWith(normalized))) {
        prefix.add(entry);
      } else if (lowerLabel.contains(normalized) ||
          lowerKeywords.any((k) => k.contains(normalized)) ||
          entry.guidance.toLowerCase().contains(normalized)) {
        partial.add(entry);
      }
    }

    return [...exact, ...prefix, ...partial];
  }

  /// Returns an exact label or keyword match in [entries], or `null`.
  static IslSignEntry? findExact(List<IslSignEntry> entries, String query) {
    final normalized = query.trim().toLowerCase();
    if (normalized.isEmpty) return null;
    for (final entry in entries) {
      if (entry.label.toLowerCase() == normalized ||
          entry.keywords.contains(normalized)) {
        return entry;
      }
    }
    return null;
  }

  /// Generates A–Z / 0–9 fingerspelling tiles for alphanumeric characters in [text].
  static List<FingerspellingTile> fingerspell(
    List<IslSignEntry> entries,
    String text,
  ) {
    final tiles = <FingerspellingTile>[];
    for (final rune in text.toUpperCase().runes) {
      final ch = String.fromCharCode(rune);
      final isLetter = rune >= 65 && rune <= 90;
      final isDigit = rune >= 48 && rune <= 57;
      if (!isLetter && !isDigit) continue;
      tiles.add(
        FingerspellingTile(character: ch, entry: findExact(entries, ch)),
      );
    }
    return List<FingerspellingTile>.unmodifiable(tiles);
  }

  /// Resolves [rawQuery] via Dictionary Lookup first, optionally falling back
  /// to A–Z / 0–9 Fingerspelling when absent from the catalog.
  static LookupOutcome lookup(
    List<IslSignEntry> entries,
    String rawQuery, {
    required String disclaimer,
    bool allowFingerspellingFallback = true,
  }) {
    final query = rawQuery.trim();
    if (query.isEmpty) {
      return LookupOutcome(
        query: '',
        kind: LookupKind.missing,
        matches: const [],
        fingerspelling: const [],
        modeLabel: dictionaryModeLabel,
        disclaimer: disclaimer,
      );
    }

    final normalized = query.toLowerCase();
    final exactMatches = <IslSignEntry>[];
    final partialMatches = <IslSignEntry>[];

    for (final entry in entries) {
      final lowerLabel = entry.label.toLowerCase();
      if (lowerLabel == normalized || entry.keywords.contains(normalized)) {
        exactMatches.add(entry);
      } else if (lowerLabel.contains(normalized) ||
          entry.keywords.any((k) => k.contains(normalized))) {
        partialMatches.add(entry);
      }
    }

    final matches = [...exactMatches, ...partialMatches];
    if (matches.isNotEmpty) {
      return LookupOutcome(
        query: query,
        kind: LookupKind.dictionaryMatch,
        matches: List<IslSignEntry>.unmodifiable(matches),
        fingerspelling: const [],
        modeLabel: dictionaryModeLabel,
        disclaimer: disclaimer,
      );
    }

    if (allowFingerspellingFallback) {
      final tiles = fingerspell(entries, query);
      if (tiles.isNotEmpty) {
        return LookupOutcome(
          query: query,
          kind: LookupKind.fingerspellingFallback,
          matches: const [],
          fingerspelling: tiles,
          modeLabel: fingerspellingModeLabel,
          disclaimer: disclaimer,
        );
      }
    }

    return LookupOutcome(
      query: query,
      kind: LookupKind.missing,
      matches: const [],
      fingerspelling: const [],
      modeLabel: dictionaryModeLabel,
      disclaimer: disclaimer,
    );
  }
}
