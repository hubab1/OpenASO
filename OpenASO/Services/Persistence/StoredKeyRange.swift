/// The unique keys that belong to one parent, such as every review of an app.
///
/// Those keys are the parent's key, "::" and the rest. Comparing a key with
/// both ends uses its unique index, which `starts(with:)` does not.
struct StoredKeyRange: Sendable {
    let first: String
    /// The first key that is no longer in the range. ";" directly follows ":".
    let end: String

    init(childrenOf parentKey: String) {
        first = parentKey + "::"
        end = parentKey + ":;"
    }
}
