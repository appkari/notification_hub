/// Shown in place of a hidden message body.
const String kHiddenBodyPlaceholder = 'Hidden message - tap to reveal';

/// What a list should show for [body] while the text is hidden.
///
/// Display only: callers keep the real text for storage, search and export.
/// An empty body stays empty, so a notification without text does not
/// suddenly look like it has hidden content.
String maskMessageBody(String body) =>
    body.isEmpty ? '' : kHiddenBodyPlaceholder;

/// Key used to remember that one notification was revealed.
String revealKeyFor(String packageName, String id) => '$packageName:$id';
