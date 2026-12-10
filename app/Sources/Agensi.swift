import Foundation

/// The paid skills (sold on Agensi): names the app looks for, and where to get them. Edit only here.
enum Agensi {
    static let referral = "ITSHAARTT"

    struct PaidSkill {
        let name: String  // skill name as in its SKILL.md
        let slug: String  // page on agensi.io/skills/
        var url: URL { URL(string: "https://agensi.io/r/\(Agensi.referral)?to=/skills/\(slug)")! }
    }

    static let memorize = PaidSkill(name: "memorize", slug: "memorize-save-what-claude-learned-to-project-memory")
    static let handoff = PaidSkill(name: "handoff", slug: "handoff-full-project-overview-for-a-new-chat")
}
