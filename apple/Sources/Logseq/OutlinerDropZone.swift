import Foundation

enum OutlinerDropPlacement: Equatable {
    case before
    case inside
    case after

    var eventValue: String {
        switch self {
        case .before: return "before"
        case .inside: return "inside"
        case .after: return "after"
        }
    }
}

struct OutlinerDropDestination: Equatable {
    let placement: OutlinerDropPlacement
    let leadingInset: CGFloat
}

enum OutlinerDropZone {
    static func placement(
        startX: CGFloat,
        dropX: CGFloat,
        rowX: CGFloat,
        rowY: CGFloat,
        rowHeight: CGFloat,
        leadingInset: CGFloat = 0
    ) -> OutlinerDropPlacement {
        let topZone = min(16, max(rowHeight, 1) * 0.25)
        if rowY < topZone { return .before }
        let indent: CGFloat = 22
        let childX = leadingInset + indent
        if dropX - startX >= indent && rowX >= childX { return .inside }
        return .after
    }
}
