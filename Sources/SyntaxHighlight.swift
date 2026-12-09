import Foundation

enum SyntaxHighlight {
    struct Output {
        let html: String
        let plainText: String
    }

    enum Language: String, CaseIterable {
        case arm = "ARM"
        case asp = "ASP"
        case assembler = "Assembler"
        case autohotkey = "AutoHotkey"
        case c = "C"
        case cpp = "C++"
        case csharp = "C#"
        case css = "CSS"
        case batch = "Batch"
        case html = "HTML"
        case ini = "INI"
        case java = "Java"
        case javascript = "JavaScript"
        case jsp = "JSP"
        case make = "Make"
        case matlab = "MATLAB"
        case powershell = "PowerShell"
        case objectiveC = "Objective-C"
        case pascal = "Pascal"
        case perl = "Perl"
        case php = "PHP"
        case r = "R"
        case ruby = "Ruby"
        case python = "Python"
        case plsql = "PL/SQL"
        case swift = "Swift"
        case tex = "TeX/LaTeX"
        case vb = "Visual Basic"
        case xml = "XML"

        var displayName: String { rawValue }

        init?(displayName: String) {
            let key = Self.normalize(displayName)
            if let exact = Self.allCases.first(where: { Self.normalize($0.rawValue) == key }) {
                self = exact
                return
            }
            let aliases: [String: Language] = [
                "cmd": .batch, "dosbatch": .batch,
                "cplusplus": .cpp, "cpp": .cpp,
                "csharp": .csharp,
                "javascript": .javascript, "js": .javascript,
                "latex": .tex, "tex": .tex,
                "objc": .objectiveC,
                "plsql": .plsql,
                "powershell": .powershell, "ps1": .powershell,
                "vb": .vb, "vbnet": .vb,
            ]
            guard let language = aliases[key] else { return nil }
            self = language
        }

        private static func normalize(_ value: String) -> String {
            value.lowercased().filter { character in
                character.isLetter || character.isNumber || character == "+" || character == "#"
            }
        }
    }

    enum Theme: String, CaseIterable {
        case xcode = "Xcode"
        case visualStudio = "Visual Studio"
        case eclipse = "Eclipse"

        var displayName: String { rawValue }

        fileprivate var palette: Palette {
            switch self {
            case .xcode:
                return Palette(
                    background: "#FFFFFF", foreground: "#000000", keyword: "#9B2393",
                    string: "#C41A16", comment: "#6C7986", number: "#1C00CF",
                    markup: "#643820", lineNumber: "#8A8A8E", border: "#D1D1D6"
                )
            case .visualStudio:
                return Palette(
                    background: "#FFFFFF", foreground: "#000000", keyword: "#0000FF",
                    string: "#A31515", comment: "#008000", number: "#098658",
                    markup: "#800000", lineNumber: "#6E6E6E", border: "#C8C8C8"
                )
            case .eclipse:
                return Palette(
                    background: "#FFFFFF", foreground: "#000000", keyword: "#7F0055",
                    string: "#2A00FF", comment: "#3F7F5F", number: "#0000C0",
                    markup: "#7F007F", lineNumber: "#787878", border: "#C0C0C0"
                )
            }
        }
    }

    struct Options {
        var showLineNumbers: Bool
        var fontFamily: String
        var fontSize: Int
        var border: Bool
        var theme: Theme

        static let `default` = Options()

        init(
            showLineNumbers: Bool = false,
            fontFamily: String = "Menlo, Consolas, monospace",
            fontSize: Int = 12,
            border: Bool = true,
            theme: Theme = .xcode
        ) {
            self.showLineNumbers = showLineNumbers
            self.fontFamily = fontFamily
            self.fontSize = fontSize
            self.border = border
            self.theme = theme
        }
    }

    static func highlight(
        _ code: String,
        language: Language,
        options: Options = .default
    ) -> Output {
        let tokens: [Token]
        if language == .html || language == .xml {
            var markupLexer = MarkupLexer(code)
            tokens = markupLexer.scan()
        } else {
            var lexer = Lexer(code, profile: Profile(language: language))
            tokens = lexer.scan()
        }
        return Output(html: render(tokens, language: language, options: options), plainText: code)
    }

    fileprivate struct Palette {
        let background: String
        let foreground: String
        let keyword: String
        let string: String
        let comment: String
        let number: String
        let markup: String
        let lineNumber: String
        let border: String
    }

    private enum Kind: String {
        case plain
        case keyword
        case string
        case comment
        case number
        case markup
    }

    private struct Token {
        var kind: Kind
        var text: String
    }

    private struct Profile {
        let lineComments: [String]
        let blockComments: [(String, String)]
        let quotes: [Character]
        let escapeCharacter: Character?
        let doublesQuotes: Bool
        let tripleQuotes: Bool
        let markupTokens: [String]
        let hashDirectives: Bool
        let caseInsensitive: Bool
        let keywords: Set<String>

        init(language: Language) {
            var lineComments: [String] = []
            var blockComments: [(String, String)] = []
            var quotes: [Character] = ["\"", "'"]
            var escapeCharacter: Character? = "\\"
            var doublesQuotes = false
            var tripleQuotes = false
            var markupTokens: [String] = []
            var hashDirectives = false
            var caseInsensitive = false
            var words = ""

            switch language {
            case .arm:
                lineComments = [";", "//"]
                blockComments = [("/*", "*/")]
                words = Self.arm
            case .asp:
                lineComments = ["'", "REM ", "REM\t"]
                markupTokens = ["<%", "%>"]
                escapeCharacter = nil
                doublesQuotes = true
                caseInsensitive = true
                words = Self.vb
            case .assembler:
                lineComments = [";"]
                words = Self.assembler
            case .autohotkey:
                lineComments = [";"]
                caseInsensitive = true
                words = Self.autohotkey
            case .c:
                lineComments = ["//"]
                blockComments = [("/*", "*/")]
                hashDirectives = true
                words = Self.c
            case .cpp:
                lineComments = ["//"]
                blockComments = [("/*", "*/")]
                hashDirectives = true
                words = Self.c + " " + Self.cpp
            case .csharp:
                lineComments = ["//"]
                blockComments = [("/*", "*/")]
                hashDirectives = true
                words = Self.csharp
            case .css:
                blockComments = [("/*", "*/")]
                words = Self.css
            case .batch:
                lineComments = ["::", "REM ", "REM\t"]
                caseInsensitive = true
                escapeCharacter = "^"
                words = Self.batch
            case .ini:
                lineComments = [";", "#"]
                escapeCharacter = nil
                words = "true false yes no on off"
            case .java:
                lineComments = ["//"]
                blockComments = [("/*", "*/")]
                words = Self.java
            case .javascript:
                lineComments = ["//"]
                blockComments = [("/*", "*/")]
                quotes = ["\"", "'", "`"]
                words = Self.javascript
            case .jsp:
                lineComments = ["//"]
                blockComments = [("<%--", "--%>"), ("/*", "*/")]
                markupTokens = ["<%", "%>"]
                words = Self.java
            case .make:
                lineComments = ["#"]
                escapeCharacter = nil
                words = Self.make
            case .matlab:
                lineComments = ["%"]
                blockComments = [("%{", "%}")]
                escapeCharacter = nil
                doublesQuotes = true
                words = Self.matlab
            case .powershell:
                lineComments = ["#"]
                blockComments = [("<#", "#>")]
                escapeCharacter = "`"
                caseInsensitive = true
                words = Self.powershell
            case .objectiveC:
                lineComments = ["//"]
                blockComments = [("/*", "*/")]
                hashDirectives = true
                words = Self.c + " " + Self.objectiveC
            case .pascal:
                lineComments = ["//"]
                blockComments = [("{", "}"), ("(*", "*)")]
                escapeCharacter = nil
                doublesQuotes = true
                caseInsensitive = true
                words = Self.pascal
            case .perl:
                lineComments = ["#"]
                words = Self.perl
            case .php:
                lineComments = ["//", "#"]
                blockComments = [("/*", "*/")]
                markupTokens = ["<?php", "<?", "?>"]
                caseInsensitive = true
                words = Self.php
            case .r:
                lineComments = ["#"]
                words = Self.r
            case .ruby:
                lineComments = ["#"]
                words = Self.ruby
            case .python:
                lineComments = ["#"]
                tripleQuotes = true
                words = Self.python
            case .plsql:
                lineComments = ["--"]
                blockComments = [("/*", "*/")]
                escapeCharacter = nil
                doublesQuotes = true
                caseInsensitive = true
                words = Self.plsql
            case .swift:
                lineComments = ["//"]
                blockComments = [("/*", "*/")]
                tripleQuotes = true
                hashDirectives = true
                words = Self.swift
            case .tex:
                lineComments = ["%"]
                escapeCharacter = nil
                quotes = []
                words = Self.tex
            case .vb:
                lineComments = ["'", "REM ", "REM\t"]
                escapeCharacter = nil
                doublesQuotes = true
                caseInsensitive = true
                words = Self.vb
            case .html, .xml:
                break
            }

            self.lineComments = lineComments.sorted { $0.count > $1.count }
            self.blockComments = blockComments.sorted { $0.0.count > $1.0.count }
            self.quotes = quotes
            self.escapeCharacter = escapeCharacter
            self.doublesQuotes = doublesQuotes
            self.tripleQuotes = tripleQuotes
            self.markupTokens = markupTokens.sorted { $0.count > $1.count }
            self.hashDirectives = hashDirectives
            self.caseInsensitive = caseInsensitive
            self.keywords = Set(words.split(whereSeparator: \.isWhitespace).map {
                caseInsensitive ? $0.lowercased() : String($0)
            })
        }

        private static let c = "auto break case char const continue default do double else enum extern float for goto if inline int long register restrict return short signed sizeof static struct switch typedef union unsigned void volatile while _Alignas _Alignof _Atomic _Bool _Complex _Generic _Imaginary _Noreturn _Static_assert _Thread_local"
        private static let cpp = "alignas alignof and and_eq asm bitand bitor bool catch char8_t char16_t char32_t class compl concept consteval constexpr constinit const_cast co_await co_return co_yield decltype delete dynamic_cast explicit export false final friend mutable namespace new noexcept not not_eq nullptr operator or or_eq override private protected public reinterpret_cast requires static_assert static_cast template this thread_local throw true try typeid typename using virtual wchar_t xor xor_eq"
        private static let csharp = "abstract as base bool break byte case catch char checked class const continue decimal default delegate do double else enum event explicit extern false finally fixed float for foreach goto if implicit in int interface internal is lock long namespace new null object operator out override params private protected public readonly ref return sbyte sealed short sizeof stackalloc static string struct switch this throw true try typeof uint ulong unchecked unsafe ushort using var virtual void volatile while async await dynamic get set value partial yield record init required file scoped when where select group into orderby join let on equals ascending descending"
        private static let java = "abstract assert boolean break byte case catch char class const continue default do double else enum extends final finally float for goto if implements import instanceof int interface long native new non-sealed package permits private protected public record return sealed short static strictfp super switch synchronized this throw throws transient true false null try var void volatile while yield module open opens requires transitive exports to uses provides with"
        private static let javascript = "as async await break case catch class const continue debugger default delete do else export extends false finally for from function get if import in instanceof let new null of return set static super switch this throw true try typeof undefined var void while with yield"
        private static let objectiveC = "instancetype id SEL IMP BOOL YES NO nil self super @interface @implementation @protocol @end @property @synthesize @dynamic @class @selector @encode @try @catch @finally @throw @optional @required nonatomic atomic retain strong weak copy assign readwrite readonly getter setter"
        private static let swift = "actor Any as associatedtype associativity async await borrowing break case catch class consuming continue convenience default defer deinit didSet do dynamic else enum extension fallthrough false fileprivate final for func get guard if import in indirect infix init inout internal is isolated lazy let macro mutating nil nonisolated nonmutating open operator optional override postfix precedencegroup prefix private protocol public repeat required rethrows return self Self set some static struct subscript super switch throw throws true try typealias unowned var weak where while willSet"
        private static let css = "align-content align-items animation background border bottom box-sizing color content display flex flex-direction flex-wrap float font font-family font-size font-weight gap grid height justify-content left margin max-height max-width media min-height min-width opacity overflow padding position right text-align top transform transition visibility width z-index important inherit initial none auto block inline flex grid absolute relative fixed sticky"
        private static let arm = "adc add adr and asr b bic bl blx bx cmn cmp eor ldm ldr ldrb ldrh lsl lsr mla mov mul mvn nop orr pop push ror rsb rsc sbc stm str strb strh sub svc teq tst"
        private static let assembler = "aaa aad aam adc add and call cbw cli cld cmp cwd dec div enter hlt inc int iret ja jae jb jbe jc je jg jge jl jle jmp jne jno jnp jns jz lahf lea leave loop mov mul neg nop not or pop push ret rol ror sar sbb shl shr stc std sti sub test xchg xlat xor ax bx cx dx si di bp sp al ah bl bh cl ch dl dh eax ebx ecx edx esi edi ebp esp"
        private static let autohotkey = "if else loop while for in break continue return global local static class extends new this true false msgbox run send sleep winget winactivate winwait hotkey hotstring func"
        private static let batch = "assoc break call cd chcp chdir cls cmd color copy date del dir do echo else endlocal erase errorlevel exist exit for goto if md mkdir move not off on path pause popd prompt pushd rd rem ren rename rmdir set setlocal shift start time title type ver verify vol"
        private static let make = "ifeq ifneq ifdef ifndef else endif include define endef export override unexport private vpath"
        private static let matlab = "break case catch classdef continue else elseif end for function global if otherwise parfor persistent return spmd switch try while true false inf nan nargin nargout varargin varargout"
        private static let powershell = "begin break catch class continue data define do dynamicparam else elseif end enum exit filter finally for foreach from function hidden if in inlinescript param process return static switch throw trap try until using var while workflow write-host write-output read-host get-childitem get-content set-content new-object select-object where-object foreach-object true false null"
        private static let pascal = "absolute and array asm begin case class const constructor destructor div do downto else end except exports file finalization finally for function goto if implementation in inherited initialization inline interface is label library mod nil not object of on operator or packed private procedure program property protected public published raise record repeat resourcestring set shl shr string then threadvar to try type unit until uses var virtual while with xor"
        private static let perl = "my our local sub use no package require if elsif else unless while until for foreach given when default return last next redo goto defined undef scalar wantarray die eval do bless ref eq ne lt le gt ge and or not xor"
        private static let php = "abstract and array as break callable case catch class clone const continue declare default die do echo else elseif empty enddeclare endfor endforeach endif endswitch endwhile enum eval exit extends final finally fn for foreach function global goto if implements include include_once instanceof insteadof interface isset list match namespace new or print private protected public readonly require require_once return static switch throw trait try unset use var while xor yield true false null this self parent"
        private static let r = "function if else repeat while for in next break return TRUE FALSE NULL NA NaN Inf library require source"
        private static let ruby = "alias and begin break case class def defined? do else elsif end ensure false for if in module next nil not or redo rescue retry return self super then true undef unless until when while yield require require_relative include extend attr_accessor attr_reader attr_writer new lambda proc"
        private static let python = "and as assert async await break case class continue def del elif else except False finally for from global if import in is lambda match None nonlocal not or pass raise return True try type while with yield"
        private static let plsql = "all alter and any as asc begin between body bulk by case check close commit connect constant create cursor declare default delete desc distinct else elsif end exception execute exists exit fetch for forall from function grant group having if in insert intersect into is loop merge minus natural no not null on open or order others out package partition pragma procedure raise record rename replace return returning rollback row rowtype savepoint select set sql start subtype table then trigger type union update values when whenever where while with"
        private static let tex = "begin end documentclass usepackage section subsection subsubsection chapter part paragraph subparagraph title author date maketitle tableofcontents textbf textit emph underline frac sqrt sum int label ref cite includegraphics document item equation align figure table center verbatim bibliography bibliographystyle"
        private static let vb = "addhandler addressof alias and andalso as boolean byref byte byval call case catch cbool cbyte cchar cdate cdbl cdec char cint class clng cobj const continue csbyte cshort csng cstr ctype cuint culng cushort date decimal declare default delegate dim directcast do double each else elseif end enum erase error event exit false finally for friend function get gettype global gosub goto handles if implements imports in inherits integer interface is isnot let lib like long loop me mod module mustinherit mustoverride mybase myclass namespace narrowing new next not nothing notinheritable notoverridable object of on operator option optional or orelse overridable overrides paramarray partial private property protected public raiseevent readonly redim rem removehandler resume return sbyte select set shadows shared short single static step stop string structure sub synclock then throw to true try trycast typeof uinteger ulong ushort using variant wend when while widening with withevents writeonly xor"
    }

    private struct Lexer {
        let characters: [Character]
        let profile: Profile
        var index = 0
        var tokens: [Token] = []

        init(_ source: String, profile: Profile) {
            characters = Array(source)
            self.profile = profile
        }

        mutating func scan() -> [Token] {
            while index < characters.count {
                if let pair = profile.blockComments.first(where: { matches($0.0, at: index) }) {
                    let start = index
                    index += pair.0.count
                    var depth = 1
                    while index < characters.count {
                        if depth == 1 && matches(pair.1, at: index) {
                            index += pair.1.count
                            break
                        }
                        if profile.hashDirectives && matches(pair.0, at: index) {
                            depth += 1
                            index += pair.0.count
                        } else {
                            index += 1
                        }
                    }
                    emit(.comment, from: start, to: index)
                    continue
                }
                if let prefix = profile.lineComments.first(where: { matches($0, at: index) }) {
                    let start = index
                    index += prefix.count
                    while index < characters.count && !characters[index].isNewline { index += 1 }
                    emit(.comment, from: start, to: index)
                    continue
                }
                if let delimiter = profile.markupTokens.first(where: { matches($0, at: index) }) {
                    let start = index
                    index += delimiter.count
                    emit(.markup, from: start, to: index)
                    continue
                }
                if profile.tripleQuotes, profile.quotes.contains(characters[index]),
                   matches(String(repeating: String(characters[index]), count: 3), at: index) {
                    scanString(quote: characters[index], triple: true)
                    continue
                }
                if profile.quotes.contains(characters[index]) {
                    scanString(quote: characters[index], triple: false)
                    continue
                }
                if characters[index].isNumber ||
                    (characters[index] == "." && index + 1 < characters.count && characters[index + 1].isNumber) {
                    scanNumber()
                    continue
                }
                if characters[index] == "#" && profile.hashDirectives {
                    let start = index
                    index += 1
                    while index < characters.count && characters[index].isLetter { index += 1 }
                    emit(.keyword, from: start, to: index)
                    continue
                }
                if isIdentifierStart(characters[index]) {
                    let start = index
                    index += 1
                    while index < characters.count && isIdentifierPart(characters[index]) { index += 1 }
                    let word = String(characters[start..<index])
                    let key = profile.caseInsensitive ? word.lowercased() : word
                    emit(profile.keywords.contains(key) ? .keyword : .plain, from: start, to: index)
                    continue
                }
                if characters[index].isWhitespace {
                    let start = index
                    index += 1
                    while index < characters.count && characters[index].isWhitespace { index += 1 }
                    emit(.plain, from: start, to: index)
                    continue
                }
                let start = index
                index += 1
                emit(.plain, from: start, to: index)
            }
            return tokens
        }

        private mutating func scanString(quote: Character, triple: Bool) {
            let start = index
            let delimiter = String(repeating: String(quote), count: triple ? 3 : 1)
            index += delimiter.count
            while index < characters.count {
                if let escape = profile.escapeCharacter, characters[index] == escape,
                   index + 1 < characters.count {
                    index += 2
                    continue
                }
                if triple && matches(delimiter, at: index) {
                    index += delimiter.count
                    break
                }
                if characters[index] == quote {
                    if !triple && profile.doublesQuotes && index + 1 < characters.count && characters[index + 1] == quote {
                        index += 2
                        continue
                    }
                    if !triple {
                        index += 1
                        break
                    }
                }
                if characters[index].isNewline && !triple && quote != "`" { break }
                index += 1
            }
            emit(.string, from: start, to: index)
        }

        private mutating func scanNumber() {
            let start = index
            if characters[index] == "0", index + 2 < characters.count,
               characters[index + 1] == "x" || characters[index + 1] == "X" {
                index += 2
                while index < characters.count && (characters[index].isHexDigit || characters[index] == "_") { index += 1 }
            } else if characters[index] == "0", index + 2 < characters.count,
                      characters[index + 1] == "b" || characters[index + 1] == "B" {
                index += 2
                while index < characters.count && characters[index] == "0" || characters[index] == "1" || characters[index] == "_" {
                    if index >= characters.count { break }
                    index += 1
                }
            } else {
                while index < characters.count && (characters[index].isNumber || characters[index] == "_") { index += 1 }
                if index + 1 < characters.count && characters[index] == "." && characters[index + 1].isNumber {
                    index += 1
                    while index < characters.count && (characters[index].isNumber || characters[index] == "_") { index += 1 }
                }
                if index < characters.count && (characters[index] == "e" || characters[index] == "E") {
                    var end = index + 1
                    if end < characters.count && (characters[end] == "+" || characters[end] == "-") { end += 1 }
                    if end < characters.count && characters[end].isNumber {
                        index = end + 1
                        while index < characters.count && (characters[index].isNumber || characters[index] == "_") { index += 1 }
                    }
                }
            }
            while index < characters.count && "uUlLfFdDmM".contains(characters[index]) { index += 1 }
            emit(.number, from: start, to: index)
        }

        private func matches(_ value: String, at start: Int) -> Bool {
            let expected = Array(value)
            guard start + expected.count <= characters.count else { return false }
            for (offset, character) in expected.enumerated() {
                let actual = characters[start + offset]
                if profile.caseInsensitive {
                    if String(actual).lowercased() != String(character).lowercased() { return false }
                } else if actual != character {
                    return false
                }
            }
            return true
        }

        private func isIdentifierStart(_ character: Character) -> Bool {
            character.isLetter || character == "_"
        }

        private func isIdentifierPart(_ character: Character) -> Bool {
            character.isLetter || character.isNumber || character == "_"
        }

        private mutating func emit(_ kind: Kind, from start: Int, to end: Int) {
            guard start < end else { return }
            let text = String(characters[start..<end])
            if tokens.last?.kind == kind {
                tokens[tokens.count - 1].text += text
            } else {
                tokens.append(Token(kind: kind, text: text))
            }
        }
    }

    private struct MarkupLexer {
        let characters: [Character]
        var index = 0
        var tokens: [Token] = []

        init(_ source: String) {
            characters = Array(source)
        }

        mutating func scan() -> [Token] {
            while index < characters.count {
                if matches("<!--", at: index) {
                    scanUntil(.comment, opening: "<!--", closing: "-->")
                } else if matches("<![CDATA[", at: index) {
                    scanUntil(.string, opening: "<![CDATA[", closing: "]]>")
                } else if characters[index] == "<" && isTagStart(index + 1) {
                    scanTag()
                } else {
                    let start = index
                    index += 1
                    while index < characters.count && characters[index] != "<" { index += 1 }
                    emit(.plain, from: start, to: index)
                }
            }
            return tokens
        }

        private mutating func scanTag() {
            let start = index
            index += 1
            if index < characters.count && (characters[index] == "/" || characters[index] == "!" || characters[index] == "?") {
                index += 1
            }
            while index < characters.count && !characters[index].isWhitespace &&
                    characters[index] != ">" && characters[index] != "/" && characters[index] != "=" {
                index += 1
            }
            emit(.markup, from: start, to: index)

            while index < characters.count {
                if characters[index] == ">" {
                    let symbolStart = index
                    index += 1
                    emit(.markup, from: symbolStart, to: index)
                    return
                }
                if characters[index] == "\"" || characters[index] == "'" {
                    let stringStart = index
                    let quote = characters[index]
                    index += 1
                    while index < characters.count && characters[index] != quote { index += 1 }
                    if index < characters.count { index += 1 }
                    emit(.string, from: stringStart, to: index)
                    continue
                }
                if characters[index].isWhitespace {
                    let spaceStart = index
                    index += 1
                    while index < characters.count && characters[index].isWhitespace { index += 1 }
                    emit(.plain, from: spaceStart, to: index)
                    continue
                }
                if characters[index] == "/" || characters[index] == "?" || characters[index] == "=" {
                    let symbolStart = index
                    index += 1
                    emit(.markup, from: symbolStart, to: index)
                    continue
                }
                let nameStart = index
                index += 1
                while index < characters.count && !characters[index].isWhitespace &&
                        characters[index] != ">" && characters[index] != "/" &&
                        characters[index] != "=" && characters[index] != "\"" && characters[index] != "'" {
                    index += 1
                }
                emit(.plain, from: nameStart, to: index)
            }
        }

        private mutating func scanUntil(_ kind: Kind, opening: String, closing: String) {
            let start = index
            index += opening.count
            while index < characters.count {
                if matches(closing, at: index) {
                    index += closing.count
                    break
                }
                index += 1
            }
            emit(kind, from: start, to: index)
        }

        private func isTagStart(_ start: Int) -> Bool {
            guard start < characters.count else { return false }
            let character = characters[start]
            return character.isLetter || character == "/" || character == "!" || character == "?" || character == "_" || character == ":"
        }

        private func matches(_ value: String, at start: Int) -> Bool {
            Array(Array(value).enumerated()).allSatisfy { offset, character in
                start + offset < characters.count && characters[start + offset] == character
            }
        }

        private mutating func emit(_ kind: Kind, from start: Int, to end: Int) {
            guard start < end else { return }
            let text = String(characters[start..<end])
            if tokens.last?.kind == kind {
                tokens[tokens.count - 1].text += text
            } else {
                tokens.append(Token(kind: kind, text: text))
            }
        }
    }

    private static func render(_ tokens: [Token], language: Language, options: Options) -> String {
        let palette = options.theme.palette
        var renderedLines: [String] = []
        var currentLine = ""

        for token in tokens {
            let parts = token.text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            for (partIndex, part) in parts.enumerated() {
                if !part.isEmpty { currentLine += styled(String(part), kind: token.kind, palette: palette) }
                if partIndex + 1 < parts.count {
                    renderedLines.append(currentLine)
                    currentLine = ""
                }
            }
        }
        renderedLines.append(currentLine)

        let body = renderedLines.enumerated().map { index, line in
            let number = options.showLineNumbers
                ? "<span class=\"sh-line-number\" style=\"display:inline-block;min-width:2.5em;margin-right:1em;text-align:right;color:\(palette.lineNumber)\">\(index + 1)</span>"
                : ""
            return "<span class=\"sh-line\" style=\"display:block;min-height:1em\">\(number)\(line)</span>"
        }.joined(separator: "\n")
        let border = options.border ? "1px solid \(palette.border)" : "0"
        let fontSize = max(1, min(options.fontSize, 200))
        let style = "background:\(palette.background);color:\(palette.foreground);border:\(border);padding:12px;overflow:auto;font-family:\(escapeHTML(options.fontFamily));font-size:\(fontSize)px;line-height:1.45"
        return "<div class=\"syntax-highlight\" data-language=\"\(escapeHTML(language.displayName))\" style=\"\(style)\"><pre style=\"margin:0;white-space:pre-wrap;word-break:break-word;font:inherit\"><code>\(body)</code></pre></div>"
    }

    private static func styled(_ text: String, kind: Kind, palette: Palette) -> String {
        let escaped = escapeHTML(text)
        switch kind {
        case .plain: return escaped
        case .keyword:
            return "<span class=\"sh-keyword\" style=\"color:\(palette.keyword)\">\(escaped)</span>"
        case .string:
            return "<span class=\"sh-string\" style=\"color:\(palette.string)\">\(escaped)</span>"
        case .comment:
            return "<span class=\"sh-comment\" style=\"color:\(palette.comment)\">\(escaped)</span>"
        case .number:
            return "<span class=\"sh-number\" style=\"color:\(palette.number)\">\(escaped)</span>"
        case .markup:
            return "<span class=\"sh-markup\" style=\"color:\(palette.markup)\">\(escaped)</span>"
        }
    }

    private static func escapeHTML(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }
}
