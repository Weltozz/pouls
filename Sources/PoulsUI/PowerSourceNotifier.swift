import Foundation
import IOKit.ps

/// Réveille l'application quand l'état d'alimentation change : niveau, branchement,
/// charge, temps restant. Aucune interrogation périodique.
///
/// La source d'IOKit est créée une seule fois, puis retirée de la boucle principale et
/// remise à chaque suspension et reprise. L'invalider pour en recréer une autre semble
/// plus propre mais fuit : IOKit garde alors le port Mach et l'inscription de l'ancienne
/// (mesuré sur macOS 27 : un port et onze blocs par cycle, et le système arrête un
/// programme qui dépasse environ 9 900 inscriptions).
///
/// L'objet doit vivre tant que la source existe : le système garde un pointeur brut vers
/// lui. Le contrôleur le possède pendant toute la vie du processus.
@MainActor
final class PowerSourceNotifier {
    private var source: CFRunLoopSource?
    private(set) var isEnabled = false
    var onChange: (() -> Void)?

    func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        if enabled {
            if source == nil {
                source = makeSource()
            }
            guard let source else { return }
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        } else if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        isEnabled = enabled
    }

    private func makeSource() -> CFRunLoopSource? {
        let context = Unmanaged.passUnretained(self).toOpaque()
        return IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let notifier = Unmanaged<PowerSourceNotifier>.fromOpaque(context).takeUnretainedValue()
            // La source est attachée à la boucle principale : on est sur le fil principal.
            MainActor.assumeIsolated {
                notifier.onChange?()
            }
        }, context)?.takeRetainedValue()
    }
}
