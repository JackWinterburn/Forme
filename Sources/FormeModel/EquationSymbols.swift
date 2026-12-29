/// The commands that stand for one character each, and what they're called aloud.
enum EquationSymbols {
    /// The character for a command, without its backslash.
    static let all: [String: (character: String, role: EquationNode.Role)] = {
        var all: [String: (String, EquationNode.Role)] = [:]
        for (role, list) in lists {
            let words = list.split(whereSeparator: \.isWhitespace)
            for index in stride(from: 0, to: words.count - 1, by: 2) { all[String(words[index])] = (String(words[index + 1]), role) }
        }
        all["|"] = ("‖", .ordinary)
        return all
    }()

    /// What a character is when it's there as itself. Some have several commands, and the first counts.
    static let roles: [String: EquationNode.Role] = {
        var roles: [String: EquationNode.Role] = [:]
        for (role, list) in lists {
            for word in list.split(whereSeparator: \.isWhitespace).enumerated().filter({ $0.offset % 2 == 1 }).map(\.element) where word.first?.isASCII == false && roles[String(word)] == nil { roles[String(word)] = role }
        }
        return roles
    }()

    private static let lists: [(EquationNode.Role, String)] = [
        (.ordinary, """
        alpha α beta β gamma γ delta δ epsilon ϵ varepsilon ε zeta ζ eta η theta θ vartheta ϑ iota ι kappa κ varkappa ϰ lambda λ mu μ nu ν xi ξ
        omicron ο pi π varpi ϖ rho ρ varrho ϱ sigma σ varsigma ς tau τ upsilon υ phi ϕ varphi φ chi χ psi ψ omega ω
        Gamma Γ Delta Δ Theta Θ Lambda Λ Xi Ξ Pi Π Sigma Σ Upsilon Υ Phi Φ Psi Ψ Omega Ω
        infty ∞ partial ∂ nabla ∇ forall ∀ exists ∃ nexists ∄ emptyset ∅ varnothing ∅ hbar ℏ hslash ℏ ell ℓ imath ı jmath ȷ Re ℜ Im ℑ wp ℘ aleph ℵ beth ℶ
        angle ∠ measuredangle ∡ triangle △ square □ Box □ blacksquare ■ lozenge ◊ Diamond ◇ bigstar ★ neg ¬ lnot ¬ top ⊤ bot ⊥ flat ♭ natural ♮ sharp ♯
        clubsuit ♣ diamondsuit ♢ heartsuit ♡ spadesuit ♠ degree ° prime ′ backprime ‵ complement ∁ eth ð mho ℧ surd √ checkmark ✓ dag † ddag ‡
        S § P ¶ pounds £ copyright © Vert ‖ vert | backslash \\ lbrack [ rbrack ] % % # # & & _ _ $ $
        """),
        (.binary, """
        pm ± mp ∓ times × div ÷ cdot ⋅ ast ∗ star ⋆ circ ∘ bullet ∙ cap ∩ cup ∪ uplus ⊎ sqcap ⊓ sqcup ⊔ vee ∨ lor ∨ wedge ∧ land ∧ setminus ∖
        smallsetminus ∖ wr ≀ diamond ⋄ oplus ⊕ ominus ⊖ otimes ⊗ oslash ⊘ odot ⊙ amalg ⨿ dagger † ddagger ‡ ltimes ⋉ rtimes ⋊ boxplus ⊞ boxtimes ⊠
        boxminus ⊟ boxdot ⊡ barwedge ⊼ veebar ⊻ curlywedge ⋏ curlyvee ⋎ triangleleft ◃ triangleright ▹ bigtriangleup △ bigtriangledown ▽ bigcirc ◯ intercal ⊺ dotplus ∔
        """),
        (.relation, """
        le ≤ leq ≤ ge ≥ geq ≥ ne ≠ neq ≠ lt < gt > ll ≪ gg ≫ lll ⋘ ggg ⋙ equiv ≡ sim ∼ simeq ≃ approx ≈ cong ≅ asymp ≍ doteq ≐ propto ∝ varpropto ∝
        leqslant ⩽ geqslant ⩾ leqq ≦ geqq ≧ lesssim ≲ gtrsim ≳ nless ≮ ngtr ≯ nleq ≰ ngeq ≱ prec ≺ succ ≻ preceq ⪯ succeq ⪰ approxeq ≊ triangleq ≜ coloneqq ≔ eqqcolon ≕
        in ∈ ni ∋ owns ∋ notin ∉ subset ⊂ supset ⊃ subseteq ⊆ supseteq ⊇ subsetneq ⊊ supsetneq ⊋ nsubseteq ⊈ nsupseteq ⊉ sqsubseteq ⊑ sqsupseteq ⊒ sqsubset ⊏ sqsupset ⊐
        mid ∣ nmid ∤ parallel ∥ nparallel ∦ perp ⟂ vdash ⊢ dashv ⊣ models ⊨ vDash ⊨ Vdash ⊩ nvdash ⊬ bowtie ⋈ smile ⌣ frown ⌢ between ≬ therefore ∴ because ∵
        to → rightarrow → gets ← leftarrow ← leftrightarrow ↔ uparrow ↑ downarrow ↓ updownarrow ↕ Rightarrow ⇒ Leftarrow ⇐ Leftrightarrow ⇔ Uparrow ⇑ Downarrow ⇓
        Updownarrow ⇕ implies ⟹ impliedby ⟸ iff ⟺ longrightarrow ⟶ longleftarrow ⟵ longleftrightarrow ⟷ Longrightarrow ⟹ Longleftarrow ⟸ Longleftrightarrow ⟺
        mapsto ↦ longmapsto ⟼ hookrightarrow ↪ hookleftarrow ↩ rightharpoonup ⇀ rightharpoondown ⇁ leftharpoonup ↼ leftharpoondown ↽ rightleftharpoons ⇌ leftrightharpoons ⇋
        nearrow ↗ searrow ↘ swarrow ↙ nwarrow ↖ nrightarrow ↛ nleftarrow ↚ nRightarrow ⇏ rightrightarrows ⇉ leftrightarrows ⇆ rightleftarrows ⇄ rightsquigarrow ⇝ leadsto ⇝
        twoheadrightarrow ↠ rightarrowtail ↣ curvearrowright ↷ circlearrowright ↻ circlearrowleft ↺ multimap ⊸ vartriangleleft ⊲ vartriangleright ⊳ trianglelefteq ⊴ trianglerighteq ⊵
        """),
        (.open, "{ { lbrace { langle ⟨ lfloor ⌊ lceil ⌈ lvert | lVert ‖ lgroup ⟮ llbracket ⟦ ulcorner ⌜ llcorner ⌞"),
        (.close, "} } rbrace } rangle ⟩ rfloor ⌋ rceil ⌉ rvert | rVert ‖ rgroup ⟯ rrbracket ⟧ urcorner ⌝ lrcorner ⌟"),
        (.punctuation, "colon :"),
        (.inner, "dots … ldots … cdots ⋯ vdots ⋮ ddots ⋱ dotsc … dotsb ⋯ dotsm ⋯ dotsi ⋯ dotso …"),
    ]

    /// Those drawn large, with whether what's below and above goes beneath and on top rather than beside.
    static let large: [String: (character: String, limits: Bool)] = [
        "sum": ("∑", true), "prod": ("∏", true), "coprod": ("∐", true), "bigcup": ("⋃", true), "bigcap": ("⋂", true), "bigsqcup": ("⨆", true),
        "bigvee": ("⋁", true), "bigwedge": ("⋀", true), "bigoplus": ("⨁", true), "bigotimes": ("⨂", true), "bigodot": ("⨀", true), "biguplus": ("⨄", true),
        "int": ("∫", false), "iint": ("∬", false), "iiint": ("∭", false), "oint": ("∮", false), "oiint": ("∯", false), "smallint": ("∫", false),
    ]

    /// Those written upright, with whether what's below goes beneath.
    static let functions: [String: (name: String, limits: Bool)] = {
        var all: [String: (String, Bool)] = [:]
        for name in "arccos arcsin arctan arg cos cosh cot coth csc deg dim exp hom ker lg ln log sec sin sinh tan tanh sgn tr rank diag".split(separator: " ") { all[String(name)] = (String(name), false) }
        for name in "det gcd inf lim max min Pr sup argmax argmin".split(separator: " ") { all[String(name)] = (String(name), true) }
        (all["limsup"], all["liminf"], all["bmod"]) = (("lim sup", true), ("lim inf", true), nil)
        return all
    }()

    /// Accents over a letter, with whether they stretch to go over more.
    static let accents: [String: (character: String, stretches: Bool)] = [
        "hat": ("\u{302}", false), "widehat": ("\u{302}", true), "bar": ("\u{304}", false), "vec": ("\u{20D7}", false), "dot": ("\u{307}", false), "ddot": ("\u{308}", false),
        "dddot": ("\u{20DB}", false), "tilde": ("\u{303}", false), "widetilde": ("\u{303}", true), "check": ("\u{30C}", false), "breve": ("\u{306}", false),
        "acute": ("\u{301}", false), "grave": ("\u{300}", false), "mathring": ("\u{30A}", false), "overrightarrow": ("\u{20D7}", true), "overleftarrow": ("\u{20D6}", true),
    ]

    static let spaces: [String: Double] = [
        ",": 3 / 18, "thinspace": 3 / 18, ":": 4 / 18, ">": 4 / 18, "medspace": 4 / 18, ";": 5 / 18, "thickspace": 5 / 18, "!": -3 / 18, "negthinspace": -3 / 18,
        " ": 0.25, "~": 0.25, "nobreakspace": 0.25, "space": 0.25, "enspace": 0.5, "quad": 1, "qquad": 2,
    ]

    static let fonts: [String: EquationNode.Font] = [
        "mathrm": .upright, "mathnormal": .automatic, "mathit": .italic, "mathbf": .bold, "boldsymbol": .boldItalic, "bm": .boldItalic, "mathbb": .blackboard, "Bbb": .blackboard,
        "mathcal": .script, "mathscr": .script, "mathfrak": .fraktur, "mathsf": .sans, "mathtt": .mono,
        "rm": .upright, "it": .italic, "bf": .bold, "cal": .script, "sf": .sans, "tt": .mono, "frak": .fraktur,
    ]

    /// What can follow \left, \right and \big. A full stop is nothing at all.
    static func delimiter(_ token: String) -> String? {
        switch token {
        case ".": ""
        case "(", ")", "[", "]", "|", "/": token
        case "<": "⟨"
        case ">": "⟩"
        case "\\{", "\\}": String(token.dropFirst())
        case "\\|": "‖"
        default:
            token.first == "\\" ? all[String(token.dropFirst())].flatMap { "{}[]⟨⟩⌊⌋⌈⌉|‖⟮⟯⟦⟧⌜⌝⌞⌟↑↓↕⇑⇓⇕\\".contains($0.character) ? $0.character : nil } : nil
        }
    }

    // MARK: Aloud

    /// For what isn't already a word.
    static let spoken: [String: String] = [
        "+": "plus", "−": "minus", "=": "equals", "<": "is less than", ">": "is greater than", "≤": "is at most", "≥": "is at least", "⩽": "is at most", "⩾": "is at least",
        "≠": "is not equal to", "≡": "is equivalent to", "≈": "is approximately", "∼": "is similar to", "≅": "is congruent to", "∝": "is proportional to", "≪": "is much less than",
        "≫": "is much greater than", "±": "plus or minus", "∓": "minus or plus", "×": "times", "⋅": "times", "÷": "divided by", "/": "over", "∗": "star", "∘": "of",
        "∈": "in", "∉": "not in", "∋": "contains", "⊂": "is a subset of", "⊆": "is a subset of or equals", "⊃": "is a superset of", "⊇": "is a superset of or equals",
        "∪": "union", "∩": "intersection", "∖": "without", "∧": "and", "∨": "or", "¬": "not", "∀": "for all", "∃": "there exists", "∄": "there does not exist", "∅": "the empty set",
        "→": "to", "⟶": "to", "←": "from", "↔": "if and only if", "⇒": "implies", "⟹": "implies", "⇐": "is implied by", "⟸": "is implied by", "⇔": "if and only if", "⟺": "if and only if",
        "↦": "maps to", "⟼": "maps to", "⇌": "is in equilibrium with", "∞": "infinity", "∂": "partial", "∇": "del", "∣": "bar", "∥": "is parallel to", "⟂": "is perpendicular to", "⊥": "perpendicular",
        "∴": "therefore", "∵": "because", "…": "and so on", "⋯": "and so on", "⋮": "and so on", "⋱": "and so on", "′": "prime", "°": "degrees", "ℏ": "h bar", "ℓ": "l", "ϵ": "epsilon", "ε": "epsilon",
        "ϕ": "phi", "φ": "phi", "ϑ": "theta", "ϱ": "rho", "ς": "sigma", "ϖ": "pi", "!": "factorial", ",": ",", ";": ";", ":": "colon", "≔": "is defined as", "⊕": "circled plus", "⊗": "circled times",
        "(": "open bracket", ")": "close bracket", "[": "open square bracket", "]": "close square bracket", "{": "open brace", "}": "close brace", "|": "bar", "‖": "double bar",
        "⟨": "open angle bracket", "⟩": "close angle bracket", "⌊": "floor of", "⌋": "end floor", "⌈": "ceiling of", "⌉": "end ceiling", "%": "percent",
        "∑": "sum", "∏": "product", "∐": "coproduct", "⋃": "union", "⋂": "intersection", "⨁": "direct sum", "⨂": "tensor product", "⋁": "or", "⋀": "and",
        "∫": "integral", "∬": "double integral", "∭": "triple integral", "∮": "contour integral", "∯": "surface integral",
        "\u{302}": "hat", "\u{304}": "bar", "\u{20D7}": "vector", "\u{307}": "dot", "\u{308}": "double dot", "\u{20DB}": "triple dot", "\u{303}": "tilde", "\u{30C}": "check", "\u{306}": "breve",
        "\u{301}": "acute", "\u{300}": "grave", "\u{30A}": "ring", "\u{20D6}": "left arrow",
    ]

    /// The command for a character, which for most is a word that can be said.
    private static let names: [String: String] = Dictionary(all.filter { $0.key.count > 1 }.map { ($0.value.character, $0.key) }) { min($0, $1) }

    static func spoken(_ character: String) -> String { spoken[character] ?? names[character].map(separated) ?? character }

    private static func separated(_ name: String) -> String { name.first?.isUppercase == true ? "capital \(name.lowercased())" : name }
}
