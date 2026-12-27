"""Shared text, image and file activation contract for the iOS Share Extension."""

SHARE_BUNDLE = "LogseqShareExtension.appex"
TEXT_KEY = "NSExtensionActivationSupportsText"
COUNT_KEYS = (
    ("image", "NSExtensionActivationSupportsImageWithMaxCount"),
    ("file", "NSExtensionActivationSupportsFileWithMaxCount"),
)


def share_activation_error(info, bundle=SHARE_BUNDLE):
    """Return an actionable error for missing or disabled share activation, else None."""
    extension = info.get("NSExtension")
    if not isinstance(extension, dict):
        return f"{bundle}: missing NSExtension dictionary"
    attributes = extension.get("NSExtensionAttributes")
    rule = attributes.get("NSExtensionActivationRule") if isinstance(attributes, dict) else None
    if not isinstance(rule, dict):
        return (f"{bundle}: missing share activation rule; add "
                "NSExtensionAttributes.NSExtensionActivationRule with text, image and file support")
    if rule.get(TEXT_KEY) is not True:
        return f"{bundle}: text sharing is disabled; set {TEXT_KEY} to true"
    for kind, key in COUNT_KEYS:
        count = rule.get(key)
        if isinstance(count, bool) or not isinstance(count, int) or count < 1:
            return f"{bundle}: {kind} sharing is disabled; set {key} to a positive integer"
    return None
