/// RFB (Remote Framebuffer) protocol implementation used by VNCChat.
///
/// The module is intentionally free of UI dependencies so it can be unit tested
/// on macOS and shared between the iOS and macOS app targets.
public enum RFB {
    /// The highest protocol version this client speaks.
    public static let protocolVersion = "RFB 003.008\n"
}
