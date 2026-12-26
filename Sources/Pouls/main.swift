import AppKit
import PoulsCore
import PoulsUI

let options = LaunchOptions(arguments: CommandLine.arguments)
if options.mode == .help {
    print(LaunchOptions.usage)
    exit(0)
}

let application = NSApplication.shared
let controller = AppController(options: options)
application.delegate = controller
// Ni icône dans le Dock ni barre de menus propre, même lancé hors du paquet d'application.
application.setActivationPolicy(.accessory)
application.run()
