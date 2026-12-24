// Types of iOS 16's SwiftUI that got more conformances later. Apple's SDK has those already, so they cannot be written for its types;
// they can for these, which have the same names in the library.
import SwiftUI

public struct KeyEquivalent {}
public struct ButtonBorderShape {}

/// Tells a list to put a section close to the one before. The SDK has it too, but does not let others use it.
public struct UseCompactSectionSpacingTraitKey: _ViewTraitKey { public static var defaultValue: Bool { fatalError() } }
