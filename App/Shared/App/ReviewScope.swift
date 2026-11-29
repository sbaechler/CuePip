import Foundation

extension AppState {
    /// Construct once per pass, never per card. Today and Review must agree
    /// even when a collection has a persistent label and a transient tag filter.
    func reviewScopeFilter() -> (MemoryItem) -> Bool {
        let tags = TagSelection(selectedTagPaths, mode: tagMatchMode)
        return { item in self.includes(item) && (tags.isEmpty || tags.includes(item.tagPaths)) }
    }
}
