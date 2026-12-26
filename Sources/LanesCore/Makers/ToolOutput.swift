import Foundation

/// Folders and files that tools fill and make again by themselves: what they download, what they build, what they
/// remember. Nobody asks an agent for those, so they aren't worth a question before they go with a copy.
enum ToolOutput {
    private static let names: Set<String> = [
        "node_modules", "bower_components", ".npm", ".pnpm-store", ".yarn", ".next", ".nuxt", ".output", ".svelte-kit", ".astro", ".turbo", ".parcel-cache", ".vite", ".angular", ".expo", ".vercel", ".netlify",
        "build", "dist", "target", ".build", ".swiftpm", "deriveddata", "xcuserdata", "pods", "carthage", ".gradle", ".kotlin", ".cxx", "obj", ".dart_tool", ".terraform",
        "__pycache__", ".venv", "venv", ".tox", ".nox", ".pytest_cache", ".mypy_cache", ".ruff_cache", ".ipynb_checkpoints", ".eggs",
        ".cache", ".sass-cache", "coverage", ".nyc_output", ".idea", ".vs", ".claude", ".ds_store", ".eslintcache", ".stylelintcache", "next-env.d.ts",
    ]
    private static let endings: Set<String> = ["pyc", "pyo", "o", "obj", "class", "tsbuildinfo", "swp", "egg-info"]

    static func isIn(_ path: String) -> Bool {
        let parts = path.split(separator: "/").map { $0.lowercased() }
        return parts.contains(where: names.contains) || parts.last.map { endings.contains(($0 as NSString).pathExtension) } == true
    }
}
