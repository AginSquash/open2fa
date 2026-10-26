import Foundation

func _debugPrint(_ obj: Any) {
    #if DEBUG
    print("DEBUG: \(obj)")
    #endif
}
