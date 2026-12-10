import ArgumentParser
import CommandLineTools
import Foundation

struct SetupProject: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "A tool to setup the required components to efficiently run and contribute to Element X iOS")
    
    @Flag(help: "Prepare and build the patched Beeper FLOE MatrixRustSDK for the iOS simulator when local SDK artifacts are missing.")
    var prepareSDK = false
    
    func run() async throws {
        try setupGitHooks()
        try brewInstall()
        try mintPackagesInstall()
        try await ensurePatchedSDK()
        try xcodegen()
    }
    
    func setupGitHooks() throws {
        try Zsh.run(command: "git config core.hooksPath .githooks")
    }
    
    func brewInstall() throws {
        // Uninstall SwiftFormat from HEAD first if it is installed.
        try Zsh.run(command: "if brew list --versions swiftformat | grep -q HEAD; then brew uninstall swiftformat; fi")
        // Uninstall Periphery from the deprecated tap first if it is installed (superseded by the homebrew-core formula).
        try Zsh.run(command: "if brew list --cask --versions periphery &> /dev/null; then brew uninstall --cask periphery; fi")
        try Zsh.run(command: "brew install xcodegen swiftgen swiftformat git-lfs sourcery mint pkl kiliankoe/formulae/swift-outdated localazy/tools/localazy periphery")
    }
    
    func mintPackagesInstall() throws {
        try Zsh.run(command: "mint install Asana/locheck")
    }
    
    func ensurePatchedSDK() async throws {
        let helperPath = "Tools/SDKPatches/BeeperFLOE/prepare_sdk.py"
        do {
            try await CI.run(.name("python3"), [helperPath, "verify"])
        } catch {
            guard prepareSDK else {
                logger.error("""
                ❌ Local Beeper FLOE patched MatrixRustSDK artifacts are missing or invalid.
                This fork does not fall back to the stock MatrixRustSDK binary.
                Prepare and build the patched SDK first:
                  python3 \(helperPath) build --simulator
                  python3 \(helperPath) build --all-ios
                Or re-run with:
                  swift run tools setup-project --prepare-sdk
                """)
                throw error
            }
            try await CI.run(.name("python3"), [helperPath, "build", "--simulator"])
        }
    }
    
    func xcodegen() throws {
        try Zsh.run(command: "xcodegen")
    }
}
