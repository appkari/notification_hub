/// Shown in place of a hidden message body.
const String kHiddenBodyPlaceholder = 'Hidden message - tap to reveal';

/// What a list should show for [body] while the text is hidden.
///
/// Display only: callers keep the real text for storage, search and export.
/// An empty body stays empty, so a notification without text does not
/// suddenly look like it has hidden content.
String maskMessageBody(String body) =>
    body.isEmpty ? '' : kHiddenBodyPlaceholder;

/// Key used to remember that one message was revealed.
///
/// [text] is part of the key: an app that updates one notification in place
/// (a chat with a new message under the same id) posts text the user has not
/// revealed yet, so the new text must be hidden again.
String revealKeyFor(String packageName, String id, [String text = '']) =>
    '$packageName:$id:${text.hashCode}';
