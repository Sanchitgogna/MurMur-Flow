// Presses and holds right Option the way a keyboard does. Usage: hold-key <seconds>
import CoreGraphics
import Foundation

func post(down: Bool) {
    let event = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: 61, keyDown: down)!
    event.type = .flagsChanged
    // Option, plus the bit that says which Option.
    event.flags = down ? CGEventFlags(rawValue: CGEventFlags.maskAlternate.rawValue | 0x40) : []
    event.post(tap: .cghidEventTap)
}

post(down: true)
Thread.sleep(forTimeInterval: Double(CommandLine.arguments[1])!)
post(down: false)
