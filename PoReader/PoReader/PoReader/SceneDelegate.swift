import UIKit

class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        // Use this method to optionally configure and attach the UIWindow `window` to the provided UIWindowScene `scene`.
        // If using a storyboard, the `window` property will automatically be initialized and attached to the scene.
        // This delegate does not imply the connecting scene or session are new (see `application:configurationForConnectingSceneSession` instead).
        guard let windowScene = (scene as? UIWindowScene) else { return }
                
        window = UIWindow(windowScene: windowScene)
        window?.frame = windowScene.coordinateSpace.bounds
        window?.backgroundColor = Appearance.backgroundColor
        window?.overrideUserInterfaceStyle = UserSettings.appearanceMode.toUIUserInterfaceStyle
        window?.rootViewController = MainTabBarController()
        window?.makeKeyAndVisible()
        
        // makeKeyAndVisible后才准确
        Appearance.configDeviceSafeAreaInsets(insets: window?.safeAreaInsets)
        
        if !connectionOptions.urlContexts.isEmpty {
            handleIncomingURLs(connectionOptions.urlContexts)
        }
    }
    
    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        handleIncomingURLs(URLContexts)
    }
}

// MARK: - File Import (AirDrop / Open In)

private extension SceneDelegate {
    enum ImportKind {
        case book
        case audio
        
        var targetDirectory: String {
            switch self {
            case .book:
                return Constants.localBookDirectory
            case .audio:
                return Constants.localAudioDirectory
            }
        }
    }
    
    func handleIncomingURLs(_ urlContexts: Set<UIOpenURLContext>) {
        var importedNames: [String] = []
        var errors: [String] = []
        
        for context in urlContexts {
            do {
                let importedName = try importFile(from: context.url)
                importedNames.append(importedName)
            } catch {
                errors.append("\(context.url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        
        if !importedNames.isEmpty {
            NotificationCenter.default.post(name: .didImportLocalFile, object: nil)
        }
        
        if !importedNames.isEmpty || !errors.isEmpty {
            let title = errors.isEmpty ? "导入成功" : (importedNames.isEmpty ? "导入失败" : "部分导入成功")
            var messages: [String] = []
            if !importedNames.isEmpty {
                messages.append("已导入：\n" + importedNames.joined(separator: "\n"))
            }
            if !errors.isEmpty {
                messages.append("失败：\n" + errors.joined(separator: "\n"))
            }
            presentImportAlert(title: title, message: messages.joined(separator: "\n\n"))
        }
    }
    
    func importFile(from sourceURL: URL) throws -> String {
        let didStartAccessing = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didStartAccessing {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }
        
        let ext = sourceURL.pathExtension.lowercased()
        let importKind: ImportKind
        switch ext {
        case "txt":
            importKind = .book
        case "mp3":
            importKind = .audio
        default:
            throw NSError(
                domain: "PoReader.FileImport",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "暂不支持 .\(ext) 格式，仅支持 txt 和 mp3"]
            )
        }
        
        let destinationURL = uniqueDestinationURL(
            in: importKind.targetDirectory,
            fileName: sourceURL.lastPathComponent
        )
        
        try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
        
        if sourceURL.path.contains("/Documents/Inbox/") {
            try? FileManager.default.removeItem(at: sourceURL)
        }
        
        let savedName = destinationURL.lastPathComponent
        switch importKind {
        case .book:
            try Database.shared.addBook(savedName)
        case .audio:
            try Database.shared.addAudio(savedName)
        }
        
        return savedName
    }
    
    func uniqueDestinationURL(in directory: String, fileName: String) -> URL {
        let directoryURL = URL(fileURLWithPath: directory, isDirectory: true)
        var candidateURL = directoryURL.appendingPathComponent(fileName)
        let fileManager = FileManager.default
        
        guard fileManager.fileExists(atPath: candidateURL.path) else {
            return candidateURL
        }
        
        let baseName = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension
        var index = 1
        while fileManager.fileExists(atPath: candidateURL.path) {
            let numberedName = ext.isEmpty ? "\(baseName) (\(index))" : "\(baseName) (\(index)).\(ext)"
            candidateURL = directoryURL.appendingPathComponent(numberedName)
            index += 1
        }
        return candidateURL
    }
    
    func presentImportAlert(title: String, message: String) {
        guard let rootVC = window?.rootViewController else { return }
        var topVC = rootVC
        while let presented = topVC.presentedViewController {
            topVC = presented
        }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "确定", style: .default))
        topVC.present(alert, animated: true)
    }
}

