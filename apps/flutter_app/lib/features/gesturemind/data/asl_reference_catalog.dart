import 'isl_reference_catalog.dart';

/// Verified offline catalog for American Sign Language (ASL) Alphabet A–Z,
/// Numbers 0–9, and Essential Deaf/Non-Speaking Everyday & Emergency Signs.
///
/// Explicitly separates **Dictionary Lookup** and **Fingerspelling** from
/// **Full ASL Grammar Translation**, which is not available in this build.
abstract final class AslReferenceCatalog {
  static const String dictionaryModeLabel =
      SignCatalogHelper.dictionaryModeLabel;
  static const String fingerspellingModeLabel =
      SignCatalogHelper.fingerspellingModeLabel;
  static const String grammarUnavailableLabel =
      'Full ASL Grammar Translation: Not available';
  static const String grammarDisclaimer =
      'Full ASL Grammar Translation is not available — this offline reference '
      'provides Dictionary Lookup and A–Z Fingerspelling guidance only and never '
      'silently substitutes English word order or generates fake hand poses.';

  static const List<IslSignEntry> allEntries = [
    // -------------------------------------------------------------------------
    // ASL Alphabet A–Z (all 1-handed; J and Z require dynamic motion)
    // -------------------------------------------------------------------------
    IslSignEntry(
      id: 'asl_alpha_a',
      label: 'A',
      category: IslCategory.alphabet,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Fold all four fingers down against the palm and '
          'rest the straight thumb upright alongside the side of the index finger.',
      keywords: ['a', 'letter a', 'asl a'],
    ),
    IslSignEntry(
      id: 'asl_alpha_b',
      label: 'B',
      category: IslCategory.alphabet,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Hold all four fingers straight up together, palm '
          'facing forward, with the thumb folded across the lower palm.',
      keywords: ['b', 'letter b', 'asl b'],
    ),
    IslSignEntry(
      id: 'asl_alpha_c',
      label: 'C',
      category: IslCategory.alphabet,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Curve the thumb and all four fingers together '
          'into an open C arc facing sideways.',
      keywords: ['c', 'letter c', 'asl c'],
    ),
    IslSignEntry(
      id: 'asl_alpha_d',
      label: 'D',
      category: IslCategory.alphabet,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Point the index finger straight up while the '
          'middle, ring, and pinky tips curve down to touch the thumb tip.',
      keywords: ['d', 'letter d', 'asl d'],
    ),
    IslSignEntry(
      id: 'asl_alpha_e',
      label: 'E',
      category: IslCategory.alphabet,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Curl all four fingertips tightly down onto the '
          'bent thumb tucked across the palm.',
      keywords: ['e', 'letter e', 'asl e'],
    ),
    IslSignEntry(
      id: 'asl_alpha_f',
      label: 'F',
      category: IslCategory.alphabet,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Touch the index fingertip and thumb tip into a '
          'circle while extending the middle, ring, and pinky fingers upward.',
      keywords: ['f', 'letter f', 'asl f'],
    ),
    IslSignEntry(
      id: 'asl_alpha_g',
      label: 'G',
      category: IslCategory.alphabet,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Point the index finger and parallel thumb '
          'horizontally to the side with the remaining fingers curled.',
      keywords: ['g', 'letter g', 'asl g'],
    ),
    IslSignEntry(
      id: 'asl_alpha_h',
      label: 'H',
      category: IslCategory.alphabet,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Extend the index and middle fingers together '
          'horizontally to the side with the thumb tucked and ring/pinky curled.',
      keywords: ['h', 'letter h', 'asl h'],
    ),
    IslSignEntry(
      id: 'asl_alpha_i',
      label: 'I',
      category: IslCategory.alphabet,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Raise only the pinky finger straight up while '
          'curling the other fingers into a fist with thumb across them.',
      keywords: ['i', 'letter i', 'asl i'],
    ),
    IslSignEntry(
      id: 'asl_alpha_j',
      label: 'J',
      category: IslCategory.alphabet,
      handedness: IslHandedness.oneHand,
      isDynamic: true,
      guidance:
          '1-hand dynamic sign: Start in the I handshape (pinky up) and sweep '
          'the pinky downward and inward to trace a J curve in the air.',
      keywords: ['j', 'letter j', 'asl j'],
      variantNote: 'Dynamic motion sign — requires temporal movement, not a static pose.',
    ),
    IslSignEntry(
      id: 'asl_alpha_k',
      label: 'K',
      category: IslCategory.alphabet,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Raise the index and middle fingers in a V and '
          'wedge the thumb tip against the base of the middle finger.',
      keywords: ['k', 'letter k', 'asl k'],
    ),
    IslSignEntry(
      id: 'asl_alpha_l',
      label: 'L',
      category: IslCategory.alphabet,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Extend the thumb horizontally and index finger '
          'vertically at a 90-degree L angle, remaining fingers curled.',
      keywords: ['l', 'letter l', 'asl l'],
    ),
    IslSignEntry(
      id: 'asl_alpha_m',
      label: 'M',
      category: IslCategory.alphabet,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Fold the index, middle, and ring fingers forward '
          'over the tucked thumb so the thumb peeks between ring and pinky.',
      keywords: ['m', 'letter m', 'asl m'],
    ),
    IslSignEntry(
      id: 'asl_alpha_n',
      label: 'N',
      category: IslCategory.alphabet,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Fold the index and middle fingers forward over '
          'the tucked thumb so the thumb peeks between middle and ring.',
      keywords: ['n', 'letter n', 'asl n'],
    ),
    IslSignEntry(
      id: 'asl_alpha_o',
      label: 'O',
      category: IslCategory.alphabet,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Curve all four fingers to meet the thumb tip, '
          'forming a round closed O.',
      keywords: ['o', 'letter o', 'asl o'],
    ),
    IslSignEntry(
      id: 'asl_alpha_p',
      label: 'P',
      category: IslCategory.alphabet,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Form the K handshape and tilt the wrist downward '
          'so the index finger points forward and middle finger points down.',
      keywords: ['p', 'letter p', 'asl p'],
    ),
    IslSignEntry(
      id: 'asl_alpha_q',
      label: 'Q',
      category: IslCategory.alphabet,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Form the G handshape and point both the index '
          'finger and thumb straight downward.',
      keywords: ['q', 'letter q', 'asl q'],
    ),
    IslSignEntry(
      id: 'asl_alpha_r',
      label: 'R',
      category: IslCategory.alphabet,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Cross the middle finger neatly behind or over '
          'the upright index finger with remaining fingers curled.',
      keywords: ['r', 'letter r', 'asl r'],
    ),
    IslSignEntry(
      id: 'asl_alpha_s',
      label: 'S',
      category: IslCategory.alphabet,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Make a closed fist with the thumb wrapped '
          'horizontally across the front of the curled fingers.',
      keywords: ['s', 'letter s', 'asl s'],
    ),
    IslSignEntry(
      id: 'asl_alpha_t',
      label: 'T',
      category: IslCategory.alphabet,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Make a fist with the thumb tip tucked up '
          'between the index and middle fingers.',
      keywords: ['t', 'letter t', 'asl t'],
    ),
    IslSignEntry(
      id: 'asl_alpha_u',
      label: 'U',
      category: IslCategory.alphabet,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Raise the index and middle fingers pressed '
          'together straight upward, remaining fingers held by thumb.',
      keywords: ['u', 'letter u', 'asl u'],
    ),
    IslSignEntry(
      id: 'asl_alpha_v',
      label: 'V',
      category: IslCategory.alphabet,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Raise and spread the index and middle fingers in '
          'a clear V shape, remaining fingers curled.',
      keywords: ['v', 'letter v', 'asl v'],
    ),
    IslSignEntry(
      id: 'asl_alpha_w',
      label: 'W',
      category: IslCategory.alphabet,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Raise and spread the index, middle, and ring '
          'fingers upward while thumb holds down the pinky.',
      keywords: ['w', 'letter w', 'asl w'],
    ),
    IslSignEntry(
      id: 'asl_alpha_x',
      label: 'X',
      category: IslCategory.alphabet,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Curl the index finger into a rigid hook while '
          'keeping the other fingers folded in a fist.',
      keywords: ['x', 'letter x', 'asl x'],
    ),
    IslSignEntry(
      id: 'asl_alpha_y',
      label: 'Y',
      category: IslCategory.alphabet,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Extend the thumb and pinky finger outward while '
          'folding the middle three fingers onto the palm.',
      keywords: ['y', 'letter y', 'asl y'],
    ),
    IslSignEntry(
      id: 'asl_alpha_z',
      label: 'Z',
      category: IslCategory.alphabet,
      handedness: IslHandedness.oneHand,
      isDynamic: true,
      guidance:
          '1-hand dynamic sign: Extend the index finger forward and draw a '
          'sharp Z path in the air.',
      keywords: ['z', 'letter z', 'asl z'],
      variantNote: 'Dynamic motion sign — requires temporal movement, not a static pose.',
    ),

    // -------------------------------------------------------------------------
    // ASL Numbers 0–9 (all 1-handed)
    // -------------------------------------------------------------------------
    IslSignEntry(
      id: 'asl_num_0',
      label: '0',
      category: IslCategory.numbers,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Touch all fingertips to the thumb tip in a '
          'closed circular O shape.',
      keywords: ['0', 'zero'],
    ),
    IslSignEntry(
      id: 'asl_num_1',
      label: '1',
      category: IslCategory.numbers,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Raise only the index finger straight up, palm '
          'facing inward or forward in counting.',
      keywords: ['1', 'one'],
    ),
    IslSignEntry(
      id: 'asl_num_2',
      label: '2',
      category: IslCategory.numbers,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Raise and separate the index and middle fingers '
          'in a V shape.',
      keywords: ['2', 'two'],
    ),
    IslSignEntry(
      id: 'asl_num_3',
      label: '3',
      category: IslCategory.numbers,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Extend the thumb, index, and middle fingers '
          'outward with ring and pinky curled.',
      keywords: ['3', 'three'],
      variantNote: 'ASL 3 uses thumb + index + middle (unlike W which uses 3 fingers without thumb).',
    ),
    IslSignEntry(
      id: 'asl_num_4',
      label: '4',
      category: IslCategory.numbers,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Extend and slightly separate all four fingers '
          'upward with the thumb tucked across the palm.',
      keywords: ['4', 'four'],
    ),
    IslSignEntry(
      id: 'asl_num_5',
      label: '5',
      category: IslCategory.numbers,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Open all five fingers and thumb spread wide.',
      keywords: ['5', 'five'],
    ),
    IslSignEntry(
      id: 'asl_num_6',
      label: '6',
      category: IslCategory.numbers,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Touch the pinky tip to the thumb tip while '
          'extending the index, middle, and ring fingers upward.',
      keywords: ['6', 'six'],
    ),
    IslSignEntry(
      id: 'asl_num_7',
      label: '7',
      category: IslCategory.numbers,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Touch the ring fingertip to the thumb tip while '
          'extending the index, middle, and pinky fingers upward.',
      keywords: ['7', 'seven'],
    ),
    IslSignEntry(
      id: 'asl_num_8',
      label: '8',
      category: IslCategory.numbers,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Touch the middle fingertip to the thumb tip '
          'while extending the index, ring, and pinky fingers upward.',
      keywords: ['8', 'eight'],
    ),
    IslSignEntry(
      id: 'asl_num_9',
      label: '9',
      category: IslCategory.numbers,
      handedness: IslHandedness.oneHand,
      isDynamic: false,
      guidance:
          '1-hand static sign: Touch the index fingertip to the thumb tip '
          '(like F) while extending the middle, ring, and pinky upward.',
      keywords: ['9', 'nine'],
    ),

    // -------------------------------------------------------------------------
    // Essential Deaf / Non-Speaking Everyday & Emergency ASL Vocabulary (36)
    // -------------------------------------------------------------------------
    IslSignEntry(
      id: 'asl_vocab_hello',
      label: 'Hello',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.oneHand,
      isDynamic: true,
      guidance:
          '1-hand dynamic sign: Touch the side of the flat open dominant hand '
          'to the temple/forehead and sweep outward like a friendly salute.',
      keywords: ['hello', 'hi', 'greetings', 'hey'],
    ),
    IslSignEntry(
      id: 'asl_vocab_thank_you',
      label: 'Thank You',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.oneHand,
      isDynamic: true,
      guidance:
          '1-hand dynamic sign: Touch the fingertips of the flat dominant hand '
          'to the chin and move the palm smoothly forward and slightly down.',
      keywords: ['thank you', 'thanks', 'thank', 'gratitude'],
    ),
    IslSignEntry(
      id: 'asl_vocab_please',
      label: 'Please',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.oneHand,
      isDynamic: true,
      guidance:
          '1-hand dynamic sign: Place the flat open palm on the center of the '
          'chest and rub in a smooth circular motion.',
      keywords: ['please', 'kindly', 'request'],
    ),
    IslSignEntry(
      id: 'asl_vocab_sorry',
      label: 'Sorry',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.oneHand,
      isDynamic: true,
      guidance:
          '1-hand dynamic sign: Form an A or S fist, place it over the center '
          'of the chest, and rub in a small circle.',
      keywords: ['sorry', 'apologize', 'excuse me', 'apology'],
    ),
    IslSignEntry(
      id: 'asl_vocab_yes',
      label: 'Yes',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.oneHand,
      isDynamic: true,
      guidance:
          '1-hand dynamic sign: Form an S fist and nod it up and down from the '
          'wrist like a nodding head.',
      keywords: ['yes', 'agree', 'yeah', 'ok'],
    ),
    IslSignEntry(
      id: 'asl_vocab_no',
      label: 'No',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.oneHand,
      isDynamic: true,
      guidance:
          '1-hand dynamic sign: Extend the index and middle fingers together '
          'and snap them shut against the thumb tip twice.',
      keywords: ['no', 'not', 'decline', 'nope'],
    ),
    IslSignEntry(
      id: 'asl_vocab_help',
      label: 'Help',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.twoHand,
      isDynamic: true,
      guidance:
          '2-hand dynamic sign: Place a closed thumbs-up A-fist onto the open '
          'upturned non-dominant palm and lift both hands upward together.',
      keywords: ['help', 'assist', 'aid', 'support', 'emergency'],
    ),
    IslSignEntry(
      id: 'asl_vocab_water',
      label: 'Water',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.oneHand,
      isDynamic: true,
      guidance:
          '1-hand dynamic sign: Form a W handshape (three fingers up) and tap '
          'the side of the index finger against the chin twice.',
      keywords: ['water', 'thirsty', 'hydration'],
    ),
    IslSignEntry(
      id: 'asl_vocab_eat',
      label: 'Eat',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.oneHand,
      isDynamic: true,
      guidance:
          '1-hand dynamic sign: Gather all fingertips to the thumb in a flat O '
          'and tap the fingertips toward the mouth twice.',
      keywords: ['eat', 'food', 'meal'],
    ),
    IslSignEntry(
      id: 'asl_vocab_drink',
      label: 'Drink',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.oneHand,
      isDynamic: true,
      guidance:
          '1-hand dynamic sign: Curve the dominant hand into a C shape as if '
          'holding a cup and tip it toward the mouth.',
      keywords: ['drink', 'beverage', 'thirsty'],
    ),
    IslSignEntry(
      id: 'asl_vocab_pain',
      label: 'Pain',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.twoHand,
      isDynamic: true,
      guidance:
          '2-hand dynamic sign: Point both extended index fingers toward each '
          'other and twist them alternately in front of the painful area.',
      keywords: ['pain', 'hurt', 'ache', 'sore', 'emergency'],
    ),
    IslSignEntry(
      id: 'asl_vocab_doctor',
      label: 'Doctor',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.twoHand,
      isDynamic: true,
      guidance:
          '2-hand dynamic sign: Tap the fingertips of a curved M/D dominant '
          'hand lightly onto the inner wrist pulse of the upturned other hand.',
      keywords: ['doctor', 'physician', 'nurse', 'medical'],
    ),
    IslSignEntry(
      id: 'asl_vocab_hospital',
      label: 'Hospital',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.oneHand,
      isDynamic: true,
      guidance:
          '1-hand dynamic sign: Use an H handshape (index and middle fingers) '
          'to trace a small cross down and across the upper opposite arm.',
      keywords: ['hospital', 'clinic', 'medical', 'emergency'],
    ),
    IslSignEntry(
      id: 'asl_vocab_bathroom',
      label: 'Bathroom',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.oneHand,
      isDynamic: true,
      guidance:
          '1-hand dynamic sign: Form the letter T (thumb tucked between index '
          'and middle) and shake the hand gently side to side.',
      keywords: ['bathroom', 'restroom', 'toilet', 'washroom'],
    ),
    IslSignEntry(
      id: 'asl_vocab_stop',
      label: 'Stop',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.twoHand,
      isDynamic: true,
      guidance:
          '2-hand dynamic sign: Bring the pinky edge of the flat dominant '
          'hand sharply down onto the flat upturned non-dominant palm.',
      keywords: ['stop', 'halt', 'cease'],
    ),
    IslSignEntry(
      id: 'asl_vocab_wait',
      label: 'Wait',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.twoHand,
      isDynamic: true,
      guidance:
          '2-hand dynamic sign: Hold both open upturned 5-hands forward at '
          'chest height and wiggle the fingers gently.',
      keywords: ['wait', 'hold on', 'pause', 'moment'],
    ),
    IslSignEntry(
      id: 'asl_vocab_more',
      label: 'More',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.twoHand,
      isDynamic: true,
      guidance:
          '2-hand dynamic sign: Form flattened-O shapes on both hands and tap '
          'the clustered fingertips together twice.',
      keywords: ['more', 'again', 'extra', 'additional'],
    ),
    IslSignEntry(
      id: 'asl_vocab_home',
      label: 'Home',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.oneHand,
      isDynamic: true,
      guidance:
          '1-hand dynamic sign: Touch clustered fingertips (flattened O) to '
          'the cheek near the mouth, then move them back toward the upper cheek/ear.',
      keywords: ['home', 'house', 'residence'],
    ),
    IslSignEntry(
      id: 'asl_vocab_family',
      label: 'Family',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.twoHand,
      isDynamic: true,
      guidance:
          '2-hand dynamic sign: Form F handshapes on both hands with thumb/index '
          'circles touching in front, then arc both outward until pinkies meet.',
      keywords: ['family', 'relatives', 'parents'],
    ),
    IslSignEntry(
      id: 'asl_vocab_love',
      label: 'Love',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.twoHand,
      isDynamic: false,
      guidance:
          '2-hand static sign: Form S fists with both hands and cross the arms '
          'inward over the chest in a warm hug pose.',
      keywords: ['love', 'care', 'affection'],
    ),
    IslSignEntry(
      id: 'asl_vocab_tired',
      label: 'Tired',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.twoHand,
      isDynamic: true,
      guidance:
          '2-hand dynamic sign: Place both curved hands with fingertips on the '
          'chest and let the wrists and shoulders drop downward.',
      keywords: ['tired', 'sleepy', 'exhausted', 'fatigue'],
    ),
    IslSignEntry(
      id: 'asl_vocab_sick',
      label: 'Sick',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.twoHand,
      isDynamic: true,
      guidance:
          '2-hand dynamic sign: Bend the middle finger of both open hands and '
          'touch one to the forehead and the other to the stomach.',
      keywords: ['sick', 'ill', 'unwell', 'nausea', 'fever'],
    ),
    IslSignEntry(
      id: 'asl_vocab_call',
      label: 'Call',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.oneHand,
      isDynamic: true,
      guidance:
          '1-hand dynamic sign: Hold a Y handshape (thumb and pinky extended) '
          'near the ear/cheek for phone call, or tap a flat hand back to summon.',
      keywords: ['call', 'phone', 'telephone', 'contact'],
      variantNote: 'Y-hand at cheek denotes phone call; tapping back of hand denotes calling someone.',
    ),
    IslSignEntry(
      id: 'asl_vocab_name',
      label: 'Name',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.twoHand,
      isDynamic: true,
      guidance:
          '2-hand dynamic sign: Form H handshapes on both hands and tap the '
          'dominant index/middle fingers across the non-dominant pair twice.',
      keywords: ['name', 'called', 'identity'],
    ),
    IslSignEntry(
      id: 'asl_vocab_who',
      label: 'Who',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.oneHand,
      isDynamic: true,
      guidance:
          '1-hand dynamic sign: Place the upright index tip near the chin/lips '
          'and wiggle the finger (or circle) with furrowed brows.',
      keywords: ['who', 'person', 'question'],
    ),
    IslSignEntry(
      id: 'asl_vocab_what',
      label: 'What',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.twoHand,
      isDynamic: true,
      guidance:
          '2-hand dynamic sign: Hold both open palms facing up in front of '
          'the torso and shake them slightly side to side with furrowed brows.',
      keywords: ['what', 'question'],
    ),
    IslSignEntry(
      id: 'asl_vocab_where',
      label: 'Where',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.oneHand,
      isDynamic: true,
      guidance:
          '1-hand dynamic sign: Raise the index finger upright and wave it '
          'crisply side to side while furrowing brows.',
      keywords: ['where', 'location', 'place', 'question'],
    ),
    IslSignEntry(
      id: 'asl_vocab_when',
      label: 'When',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.twoHand,
      isDynamic: true,
      guidance:
          '2-hand dynamic sign: Hold the non-dominant index finger upright, '
          'circle the dominant index around it once, and touch the tips.',
      keywords: ['when', 'time', 'question'],
    ),
    IslSignEntry(
      id: 'asl_vocab_good',
      label: 'Good',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.twoHand,
      isDynamic: true,
      guidance:
          '2-hand (or 1-hand) dynamic sign: Touch flat fingertips to the chin '
          'and bring the hand smoothly down into the open non-dominant palm.',
      keywords: ['good', 'fine', 'well', 'great'],
      variantNote: 'Commonly signed 1-handed in casual ASL by moving flat hand forward from chin.',
    ),
    IslSignEntry(
      id: 'asl_vocab_bad',
      label: 'Bad',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.oneHand,
      isDynamic: true,
      guidance:
          '1-hand dynamic sign: Touch flat fingertips to the chin and flip '
          'the hand downward so the palm faces away.',
      keywords: ['bad', 'poor', 'wrong'],
    ),
    IslSignEntry(
      id: 'asl_vocab_friend',
      label: 'Friend',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.twoHand,
      isDynamic: true,
      guidance:
          '2-hand dynamic sign: Hook both bent index fingers together, then '
          'flip wrists and hook them together the opposite way.',
      keywords: ['friend', 'buddy', 'companion'],
    ),
    IslSignEntry(
      id: 'asl_vocab_want',
      label: 'Want',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.twoHand,
      isDynamic: true,
      guidance:
          '2-hand dynamic sign: Hold both open palms upward with fingers '
          'slightly clawed and pull both hands smoothly inward toward the body.',
      keywords: ['want', 'desire', 'wish'],
    ),
    IslSignEntry(
      id: 'asl_vocab_need',
      label: 'Need',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.oneHand,
      isDynamic: true,
      guidance:
          '1-hand dynamic sign: Form an X handshape (hooked index finger) and '
          'bend the wrist downward firmly once or twice.',
      keywords: ['need', 'must', 'require', 'urgent'],
    ),
    IslSignEntry(
      id: 'asl_vocab_understand',
      label: 'Understand',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.oneHand,
      isDynamic: true,
      guidance:
          '1-hand dynamic sign: Hold a closed fist near the temple and flick '
          'the index finger straight upward like a lightbulb.',
      keywords: ['understand', 'comprehend', 'got it'],
    ),
    IslSignEntry(
      id: 'asl_vocab_finish',
      label: 'Finish',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.twoHand,
      isDynamic: true,
      guidance:
          '2-hand dynamic sign: Hold both open 5-hands facing inward and flip '
          'both wrists outward sharply to indicate done or finished.',
      keywords: ['finish', 'done', 'complete', 'over'],
    ),
    IslSignEntry(
      id: 'asl_vocab_hungry',
      label: 'Hungry',
      category: IslCategory.vocabulary,
      handedness: IslHandedness.oneHand,
      isDynamic: true,
      guidance:
          '1-hand dynamic sign: Form a C handshape with the palm facing inward '
          'and slide it straight down the center of the chest.',
      keywords: ['hungry', 'appetite', 'starving'],
    ),
  ];

  static List<IslSignEntry> byCategory(IslCategory category) =>
      SignCatalogHelper.byCategory(allEntries, category);

  static List<IslSignEntry> get alphabet => byCategory(IslCategory.alphabet);
  static List<IslSignEntry> get numbers => byCategory(IslCategory.numbers);
  static List<IslSignEntry> get vocabulary => byCategory(IslCategory.vocabulary);

  /// Searches ASL entries by label, keywords, or guidance text.
  static List<IslSignEntry> search(String query, {IslCategory? category}) =>
      SignCatalogHelper.search(allEntries, query, category: category);

  /// Returns an exact label or keyword match in the ASL catalog, or `null`.
  static IslSignEntry? findExact(String query) =>
      SignCatalogHelper.findExact(allEntries, query);

  /// Generates ASL A–Z / 0–9 fingerspelling tiles for alphanumeric characters in [text].
  static List<FingerspellingTile> fingerspell(String text) =>
      SignCatalogHelper.fingerspell(allEntries, text);

  /// Resolves a word, letter, number, or phrase via Dictionary Lookup first,
  /// optionally falling back to ASL A–Z / 0–9 Fingerspelling when missing.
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
