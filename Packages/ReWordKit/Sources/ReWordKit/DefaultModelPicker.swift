import Foundation

/// One rule for every cloud provider, independent of today's model names: among the provider's
/// own general text models, take the freshest generation that has a non-heavy model, and in it the
/// fastest tier. Stable models win over previews. Always a concrete model, never an alias.
public enum DefaultModelPicker {
    /// Tier words seen across providers; a new line-up still falls through to "standard" and the
    /// freshest generation, so an unknown naming scheme degrades gracefully instead of failing.
    static let fastTier = ["mini", "flash", "haiku"]
    static let lightTier = ["lite", "nano", "small", "fast"]
    static let heavyTier = ["pro", "opus", "ultra", "max", "large"]

    public static func pick(for kind: ProviderKind, models: [ModelInfo], excluding excluded: Set<String> = []) -> String? {
        guard kind.isCloud else { return nil }
        let all = ModelCatalog.candidates(models, for: kind).filter { !excluded.contains($0.id) }
        let stable = all.filter { !ModelCatalog.isPreview($0.id) }
        let ordered = ModelCatalog.newestFirst(stable.isEmpty ? all : stable)
        guard let newest = ordered.first else { return nil }

        // Generations, freshest first (models sharing a version; undated, unversioned ids form one group).
        var generations: [[ModelInfo]] = []
        for m in ordered {
            if let last = generations.last?.first,
               ModelCatalog.compare(ModelCatalog.version(of: last.id), ModelCatalog.version(of: m.id)) == 0 {
                generations[generations.count - 1].append(m)
            } else if let i = generations.firstIndex(where: {
                ModelCatalog.compare(ModelCatalog.version(of: $0[0].id), ModelCatalog.version(of: m.id)) == 0
            }) {
                generations[i].append(m)
            } else {
                generations.append([m])
            }
        }
        for generation in generations {
            let ranked = generation.map { ($0, tier($0.id)) }.filter { $0.1 < 3 }
            if let best = ranked.min(by: { $0.1 < $1.1 }) { return best.0.id }  // stable order = freshest first
        }
        return newest.id  // only heavy models exist
    }

    /// 0 fast, 1 light, 2 standard, 3 heavy.
    static func tier(_ id: String) -> Int {
        let words = id.lowercased().split(separator: "-").map(String.init)
        func has(_ list: [String]) -> Bool { words.contains { w in list.contains { w.hasPrefix($0) } } }
        if has(lightTier) { return 1 }  // "flash-lite" is lighter than "flash"
        if has(fastTier) { return 0 }
        if has(heavyTier) { return 3 }
        return 2
    }
}
