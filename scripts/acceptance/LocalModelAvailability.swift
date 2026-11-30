import Foundation
#if canImport(FoundationModels)
import FoundationModels
if #available(macOS 26, *) { print(SystemLanguageModel.default.availability) }
else { print("The installed OS does not provide Foundation Models.") }
#else
print("Foundation Models is unavailable in this SDK.")
#endif
