// iOS 18 lets an app say which tools the PKToolPicker shows. iOS 16 always shows its own, so these say what the app wants and no more
// (gaps/Classes.m has the classes).
import PencilKit

@_silgen_name("encore_tool_item") private func item(_ kind: NSString, _ identifier: NSString?) -> AnyObject

// Written under Apple's names because Swift cannot call an initialiser that the class does not have. An initialiser owns what it is given.
@_silgen_name("$sSo22PKToolPickerInkingItemC9PencilKitE4type5color5width10identifierAbC12PKInkingToolV7InkTypeO_So7UIColorCSg12CoreGraphics7CGFloatVSgSSSgtcfC")
public func inkingItem(_ type: __owned PKInkingTool.InkType, _ color: __owned UIColor?, _ width: CGFloat?, _ identifier: __owned String?) -> AnyObject {
    item("PKToolPickerInkingItem", (identifier ?? type.rawValue) as NSString)
}
@_silgen_name("$sSo22PKToolPickerEraserItemC9PencilKitE4typeAbC12PKEraserToolV0C4TypeO_tcfC")
public func eraserItem(_ type: __owned PKEraserTool.EraserType) -> AnyObject { item("PKToolPickerEraserItem", "com.apple.eraser") }
