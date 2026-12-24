import Foundation
import KeyboardItdaEngine

/// `langpack judge <pack> <words.tsv> [--joined | --context]`: how the engine judges each word on its own,
/// for trying a rule on words picked out of a log. In: 한 or 영 (the mode typed in), keys, then anything.
/// With `--joined` the third field is what stands before the word (`Decider.joinedVerdict`); with
/// `--context` it is the language of the word before (한, 영 or ?) and the fourth is `t` in a terminal.
/// Out: the same row with the reason, the margin and what the word would become (- for as typed).
enum Judge {
    static func main(arguments: [String]) throws {
        guard arguments.count > 3 else { return print("langpack judge <pack> <words.tsv>") }
        let joined = arguments.contains("--joined")
        let context = arguments.contains("--context")
        let decider = try loadDecider(URL(fileURLWithPath: arguments[2]))
        for line in try String(contentsOfFile: arguments[3], encoding: .utf8).split(separator: "\n") {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 2 else { continue }
            let screen: InputMode = fields[0] == "한" ? .korean : .english
            let verdict = joined
                ? decider.joinedVerdict(word: fields[1], trailing: " ", before: fields[2], screen: screen)
                : decider.verdict(word: fields[1], trailing: " ", screen: screen,
                                  previousWasKorean: context && fields[2] != "?" ? fields[2] == "한" : nil,
                                  inTerminal: context && fields[3] == "t")
            let becomes = verdict?.plan.map { String($0.insert.dropLast()) } ?? "-"
            print((fields + [verdict?.reason.rawValue ?? "-", String(format: "%.2f", verdict?.margin ?? 0), becomes]).joined(separator: "\t"))
        }
    }
}
