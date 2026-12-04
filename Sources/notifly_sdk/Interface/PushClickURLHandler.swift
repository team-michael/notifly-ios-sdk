import Foundation

/// Handles the destination URL and original payload of a tapped Notifly push.
///
/// Return `true` to handle the URL in the app or `false` to use the SDK's default
/// URL handling. The SDK tracks the click in either case.
///
/// Register with `Notifly.setPushClickURLHandler(handler:)`. The handler runs
/// synchronously on the thread processing the push response. Perform UI work
/// on the main thread.
public typealias PushClickURLHandler = (URL, [AnyHashable: Any]) -> Bool
