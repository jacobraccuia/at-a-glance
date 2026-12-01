import Foundation

/// Display names. Same defaults as the web client config, not baked into the bundle id.
enum Branding {
    static let appName = "Taskr"
    /// Live server. Phone and computer share this account.
    static let apiBase = URL(string: "https://server-production-1374.up.railway.app/api")!
    /// iOS OAuth client. The web client is the audience the server checks.
    static let googleClientID = "856078218533-31h8lur4e5hljke5hmuovcls6pr14j0m.apps.googleusercontent.com"
    static let googleServerClientID = "856078218533-rs6q4rhbvnbc1llb3tmcllhphe48dbaf.apps.googleusercontent.com"
}
