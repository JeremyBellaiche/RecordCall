import Foundation

/// La salutation de l'écran d'accueil, selon l'heure.
public enum Greeting {
    /// Matin de 5 h à midi, après-midi jusqu'à 18 h, soir ensuite.
    public static func key(hour: Int) -> String {
        switch hour {
        case 5..<12: "home.greeting.morning"
        case 12..<18: "home.greeting.afternoon"
        default: "home.greeting.evening"
        }
    }

    public static func text(at date: Date = Date(), calendar: Calendar = .current) -> String {
        tr(key(hour: calendar.component(.hour, from: date)))
    }
}
