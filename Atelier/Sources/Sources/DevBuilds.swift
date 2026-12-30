import Foundation
import SourceKit

/// Include Dev Builds: the switch a source's team gets, for the builds it
/// keeps in the file the source's `atelierDevSource` names, usually in a
/// private GitHub repo. Shown only while the user's GitHub account could
/// read the file at the last refresh.
enum DevBuilds {
	static let preferences = DevBuildPreferences()
	static let cache = DevSourceCache()
}
