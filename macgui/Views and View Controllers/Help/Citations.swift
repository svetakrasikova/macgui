//
//  Citations.swift
//  macgui
//
//  The papers to cite for the program and for the methods its tools use, and the button that
//  copies a citation: wherever the program shows a citation, a small button beside it puts the
//  citation on the clipboard, to be pasted into a manuscript.
//

import Cocoa

/// A paper (or a program) to cite.
struct Citation: Equatable {

    /// What it is cited for, in a few words ("RevBayes", "The TKF91 model").
    let name: String
    /// The citation, as it is pasted into a list of references.
    let text: String

    // MARK: The citations

    static let revBayes = Citation(name: "RevBayes", text: "Höhna, S., M. J. Landis, T. A. Heath, B. Boussau, N. Lartillot, B. R. Moore, J. P. Huelsenbeck, and F. Ronquist. 2016. RevBayes: Bayesian phylogenetic inference using graphical models and an interactive model-specification language. Systematic Biology 65:726–736.")
    static let paup = Citation(name: "PAUP*", text: PaupLocation.citation)
    static let tkf91 = Citation(name: "The TKF91 model of insertion and deletion", text: "Thorne, J. L., H. Kishino, and J. Felsenstein. 1991. An evolutionary model for maximum likelihood alignment of DNA sequences. Journal of Molecular Evolution 33:114–124.")
    static let tkf91Algorithm = Citation(name: "The probability of an alignment under the TKF91 model on a tree", text: "Lunter, G. A., I. Miklós, Y. S. Song, and J. Hein. 2003. An efficient algorithm for statistical multiple alignment on arbitrary phylogenetic trees. Journal of Computational Biology 10:869–889.")
    static let pip = Citation(name: "The Poisson Indel Process", text: "Bouchard-Côté, A., and M. I. Jordan. 2013. Evolutionary inference via the Poisson Indel Process. Proceedings of the National Academy of Sciences of the United States of America 110:1160–1166.")
    static let stochasticMapping = Citation(name: "Stochastic mapping", text: "Nielsen, R. 2002. Mapping mutations on phylogenies. Systematic Biology 51:729–739.")
    static let stochasticMappingOfCharacters = Citation(name: "Stochastic mapping", text: "Huelsenbeck, J. P., R. Nielsen, and J. P. Bollback. 2003. Stochastic mapping of morphological characters. Systematic Biology 52:131–158.")
    static let alignmentUncertainty = Citation(name: "The alignment uncertainty plot", text: "Redelings, B. D., and M. A. Suchard. 2005. Joint Bayesian estimation of alignment and phylogeny. Systematic Biology 54:401–418.")
    static let alignmentMetric = Citation(name: "The distance between alignments", text: "Schwartz, A. S., E. W. Myers, and L. Pachter. 2005. Alignment metric accuracy. arXiv:q-bio/0510052.")
    static let clustalOmega = Citation(name: "Clustal Omega", text: "Sievers, F., A. Wilm, D. Dineen, T. J. Gibson, K. Karplus, W. Li, R. Lopez, H. McWilliam, M. Remmert, J. Söding, J. D. Thompson, and D. G. Higgins. 2011. Fast, scalable generation of high-quality protein multiple sequence alignments using Clustal Omega. Molecular Systems Biology 7:539.")
    static let mafft = Citation(name: "MAFFT", text: "Katoh, K., and D. M. Standley. 2013. MAFFT multiple sequence alignment software version 7: improvements in performance and usability. Molecular Biology and Evolution 30:772–780.")
    static let muscle = Citation(name: "MUSCLE", text: "Edgar, R. C. 2004. MUSCLE: multiple sequence alignment with high accuracy and high throughput. Nucleic Acids Research 32:1792–1797.")
    static let tCoffee = Citation(name: "T-Coffee", text: "Notredame, C., D. G. Higgins, and J. Heringa. 2000. T-Coffee: a novel method for fast and accurate multiple sequence alignment. Journal of Molecular Biology 302:205–217.")
    static let dialign = Citation(name: "DIALIGN", text: "Morgenstern, B. 1999. DIALIGN 2: improvement of the segment-to-segment approach to multiple sequence alignment. Bioinformatics 15:211–218.")
    static let probCons = Citation(name: "ProbCons", text: "Do, C. B., M. S. P. Mahabhashyam, M. Brudno, and S. Batzoglou. 2005. ProbCons: probabilistic consistency-based multiple sequence alignment. Genome Research 15:330–340.")

    // The model, and how it is sampled.
    static let graphicalModels = Citation(name: "Graphical models of phylogenetic analyses", text: "Höhna, S., T. A. Heath, B. Boussau, M. J. Landis, F. Ronquist, and J. P. Huelsenbeck. 2014. Probabilistic graphical model representation in phylogenetics. Systematic Biology 63:753–771.")
    static let likelihood = Citation(name: "The likelihood of a tree", text: "Felsenstein, J. 1981. Evolutionary trees from DNA sequences: a maximum likelihood approach. Journal of Molecular Evolution 17:368–376.")
    static let jukesCantor = Citation(name: "The Jukes-Cantor model", text: "Jukes, T. H., and C. R. Cantor. 1969. Evolution of protein molecules. Pp. 21–132 in H. N. Munro, ed. Mammalian Protein Metabolism. Academic Press, New York.")
    static let kimura80 = Citation(name: "The K80 model", text: "Kimura, M. 1980. A simple method for estimating evolutionary rates of base substitutions through comparative studies of nucleotide sequences. Journal of Molecular Evolution 16:111–120.")
    static let kimura81 = Citation(name: "The K81 model", text: "Kimura, M. 1981. Estimation of evolutionary distances between homologous nucleotide sequences. Proceedings of the National Academy of Sciences of the United States of America 78:454–458.")
    static let hky = Citation(name: "The HKY model", text: "Hasegawa, M., H. Kishino, and T. Yano. 1985. Dating of the human-ape splitting by a molecular clock of mitochondrial DNA. Journal of Molecular Evolution 22:160–174.")
    static let tamura92 = Citation(name: "The T92 model", text: "Tamura, K. 1992. Estimation of the number of nucleotide substitutions when there are strong transition-transversion and G+C-content biases. Molecular Biology and Evolution 9:678–687.")
    static let tamuraNei = Citation(name: "The TN93 model", text: "Tamura, K., and M. Nei. 1993. Estimation of the number of nucleotide substitutions in the control region of mitochondrial DNA in humans and chimpanzees. Molecular Biology and Evolution 10:512–526.")
    static let gtr = Citation(name: "The GTR model", text: "Tavaré, S. 1986. Some probabilistic and statistical problems in the analysis of DNA sequences. Lectures on Mathematics in the Life Sciences 17:57–86.")
    static let gammaRates = Citation(name: "Gamma-distributed rates among sites", text: "Yang, Z. 1994. Maximum likelihood phylogenetic estimation from DNA sequences with variable rates over sites: approximate methods. Journal of Molecular Evolution 39:306–314.")
    static let invariableSites = Citation(name: "Invariable sites", text: "Hasegawa, M., H. Kishino, and T. Yano. 1985. Dating of the human-ape splitting by a molecular clock of mitochondrial DNA. Journal of Molecular Evolution 22:160–174.")
    static let invariableSitesAndGamma = Citation(name: "Invariable sites with gamma-distributed rates", text: "Gu, X., Y.-X. Fu, and W.-H. Li. 1995. Maximum likelihood estimation of the heterogeneity of substitution rate among nucleotide sites. Molecular Biology and Evolution 12:546–557.")
    static let mk = Citation(name: "The Mk model of discrete morphological characters", text: "Lewis, P. O. 2001. A likelihood approach to estimating phylogeny from discrete morphological character data. Systematic Biology 50:913–925.")
    static let jones = Citation(name: "The JTT model", text: "Jones, D. T., W. R. Taylor, and J. M. Thornton. 1992. The rapid generation of mutation data matrices from protein sequences. Computer Applications in the Biosciences 8:275–282.")
    static let wag = Citation(name: "The WAG model", text: "Whelan, S., and N. Goldman. 2001. A general empirical model of protein evolution derived from multiple protein families using a maximum-likelihood approach. Molecular Biology and Evolution 18:691–699.")
    static let lg = Citation(name: "The LG model", text: "Le, S. Q., and O. Gascuel. 2008. An improved general amino acid replacement matrix. Molecular Biology and Evolution 25:1307–1320.")
    static let dayhoff = Citation(name: "The Dayhoff model", text: "Dayhoff, M. O., R. M. Schwartz, and B. C. Orcutt. 1978. A model of evolutionary change in proteins. Pp. 345–352 in M. O. Dayhoff, ed. Atlas of Protein Sequence and Structure, vol. 5, suppl. 3. National Biomedical Research Foundation, Washington, D.C.")
    static let blosum = Citation(name: "The BLOSUM62 model", text: "Henikoff, S., and J. G. Henikoff. 1992. Amino acid substitution matrices from protein blocks. Proceedings of the National Academy of Sciences of the United States of America 89:10915–10919.")
    static let goldmanYang = Citation(name: "The Goldman-Yang codon model", text: "Goldman, N., and Z. Yang. 1994. A codon-based model of nucleotide substitution for protein-coding DNA sequences. Molecular Biology and Evolution 11:725–736.")
    static let museGaut = Citation(name: "The Muse-Gaut codon model", text: "Muse, S. V., and B. S. Gaut. 1994. A likelihood approach for comparing synonymous and nonsynonymous nucleotide substitution rates, with application to the chloroplast genome. Molecular Biology and Evolution 11:715–724.")
    static let covarion = Citation(name: "The covarion model", text: "Tuffley, C., and M. Steel. 1998. Modeling the covarion hypothesis of nucleotide substitution. Mathematical Biosciences 147:63–91.")
    static let dec = Citation(name: "The DEC model of geographic range evolution", text: "Ree, R. H., and S. A. Smith. 2008. Maximum likelihood inference of geographic range evolution by dispersal, local extinction, and cladogenesis. Systematic Biology 57:4–14.")
    static let birthDeath = Citation(name: "The birth-death process", text: "Nee, S., R. M. May, and P. H. Harvey. 1994. The reconstructed evolutionary process. Philosophical Transactions of the Royal Society of London B 344:305–311.")
    static let fossilizedBirthDeath = Citation(name: "The fossilized birth-death process", text: "Heath, T. A., J. P. Huelsenbeck, and T. Stadler. 2014. The fossilized birth-death process for coherent calibration of divergence-time estimates. Proceedings of the National Academy of Sciences of the United States of America 111:E2957–E2966.")
    static let coalescent = Citation(name: "The coalescent", text: "Kingman, J. F. C. 1982. The coalescent. Stochastic Processes and their Applications 13:235–248.")
    static let multispeciesCoalescent = Citation(name: "The multispecies coalescent", text: "Rannala, B., and Z. Yang. 2003. Bayes estimation of species divergence times and ancestral population sizes using DNA sequences from multiple loci. Genetics 164:1645–1656.")
    static let bisse = Citation(name: "State-dependent speciation and extinction", text: "Maddison, W. P., P. E. Midford, and S. P. Otto. 2007. Estimating a binary character's effect on speciation and extinction. Systematic Biology 56:701–710.")
    static let reversibleJump = Citation(name: "Reversible-jump MCMC", text: "Green, P. J. 1995. Reversible jump Markov chain Monte Carlo computation and Bayesian model determination. Biometrika 82:711–732.")
    static let metropolis = Citation(name: "Markov chain Monte Carlo", text: "Metropolis, N., A. W. Rosenbluth, M. N. Rosenbluth, A. H. Teller, and E. Teller. 1953. Equation of state calculations by fast computing machines. Journal of Chemical Physics 21:1087–1092.")
    static let hastings = Citation(name: "Markov chain Monte Carlo", text: "Hastings, W. K. 1970. Monte Carlo sampling methods using Markov chains and their applications. Biometrika 57:97–109.")
    static let metropolisCoupling = Citation(name: "Metropolis-coupled MCMC", text: "Geyer, C. J. 1991. Markov chain Monte Carlo maximum likelihood. Pp. 156–163 in E. M. Keramidas, ed. Computing Science and Statistics: Proceedings of the 23rd Symposium on the Interface. Interface Foundation, Fairfax Station, Virginia.")
    static let metropolisCouplingInPhylogenetics = Citation(name: "Metropolis-coupled MCMC", text: "Altekar, G., S. Dwarkadas, J. P. Huelsenbeck, and F. Ronquist. 2004. Parallel Metropolis coupled Markov chain Monte Carlo for Bayesian phylogenetic inference. Bioinformatics 20:407–415.")
    static let steppingStone = Citation(name: "Stepping-stone sampling of the marginal likelihood", text: "Xie, W., P. O. Lewis, Y. Fan, L. Kuo, and M.-H. Chen. 2011. Improving marginal likelihood estimation for Bayesian phylogenetic model selection. Systematic Biology 60:150–160.")
    static let pathSampling = Citation(name: "Path sampling of the marginal likelihood", text: "Lartillot, N., and H. Philippe. 2006. Computing Bayes factors using thermodynamic integration. Systematic Biology 55:195–207.")

    /// Every citation the program knows.
    static let all: [Citation] = [revBayes, paup, tkf91, tkf91Algorithm, pip, stochasticMapping, stochasticMappingOfCharacters,
                                  alignmentUncertainty, alignmentMetric, clustalOmega, mafft, muscle, tCoffee, dialign, probCons,
                                  graphicalModels, likelihood, jukesCantor, kimura80, kimura81, hky, tamura92, tamuraNei, gtr,
                                  gammaRates, invariableSitesAndGamma, mk, jones, wag, lg, dayhoff, blosum, goldmanYang,
                                  museGaut, covarion, dec, birthDeath, fossilizedBirthDeath, coalescent, multispeciesCoalescent,
                                  bisse, reversibleJump, metropolis, hastings, metropolisCoupling, metropolisCouplingInPhylogenetics,
                                  steppingStone, pathSampling]

    /// What to cite for a distribution or function of the Rev language, by its name. (A name
    /// that begins with one of these, such as fnGTR in fnGTRRateMatrix, is not that name.)
    static let byRevName: [(names: [String], citations: [Citation])] = [
        (["dnPhyloCTMC", "dnPhyloCTMCDA", "dnPhyloCTMCClado", "dnPhyloCTMCDollo"], [likelihood]),
        (["fnJC"], [jukesCantor]),
        (["fnK80"], [kimura80]),
        (["fnK81"], [kimura81]),
        (["fnF81"], [likelihood]),
        (["fnHKY"], [hky]),
        (["fnT92"], [tamura92]),
        (["fnTrN"], [tamuraNei]),
        (["fnGTR"], [gtr]),
        (["fnDiscretizeGamma", "fnGammaASRV"], [gammaRates]),
        (["fnJones"], [jones]),
        (["fnWAG"], [wag]),
        (["fnLG"], [lg]),
        (["fnDayhoff"], [dayhoff]),
        (["fnBlosum62"], [blosum]),
        (["fnCodon", "fnCodonGY94"], [goldmanYang]),
        (["fnCodonMG94", "fnCodonMG94K"], [museGaut]),
        (["fnCovarion", "fnCovarionRateMatrix"], [covarion]),
        (["fnDECRateMatrix", "fnDECCladoProbs"], [dec]),
        (["dnBDP", "dnBirthDeath", "dnBirthDeathProcess", "dnYule"], [birthDeath]),
        (["dnFBDP", "dnFossilizedBirthDeath", "dnFossilizedBirthDeathProcess"], [fossilizedBirthDeath]),
        (["dnCoalescent"], [coalescent]),
        (["dnMultiSpeciesCoalescent", "dnMultiSpeciesCoalescentUniformPrior", "dnMultiSpeciesCoalescentInverseGamma"], [multispeciesCoalescent]),
        (["dnCDBDP", "dnCDCladoBDP", "dnCharacterDependentBirthDeathProcess"], [bisse]),
        (["dnReversibleJumpMixture", "dnRJMixture"], [reversibleJump]),
        (["dnPhyloTKF91"], [tkf91, tkf91Algorithm]),
        (["dnPhyloPIP"], [pip]),
    ]

    /// The names of the Rev language in a script: what begins with dn, fn, mv or mn.
    static func revNames(in script: String) -> Set<String> {
        var names: Set<String> = []
        var word = ""
        for character in script + " " {
            if character.isLetter || character.isNumber || character == "_" {
                word.append(character)
            } else {
                if word.count > 2, ["dn", "fn", "mv", "mn"].contains(String(word.prefix(2))) { names.insert(word) }
                word = ""
            }
        }
        return names
    }

    /// What to cite for a model, found in its Rev script: the models of substitution, the
    /// variation of rates among sites, the tree priors and other parts a paper is known for.
    static func of(revScript script: String) -> [Citation] {
        let names = revNames(in: script)
        var found: [Citation] = []
        func add(_ citations: [Citation]) {
            for citation in citations where !found.contains(where: { $0.text == citation.text }) { found.append(citation) }
        }
        for entry in byRevName where entry.names.contains(where: names.contains) { add(entry.citations) }
        // a proportion of invariable sites is an argument (pInv) of the distribution of the data
        let squeezed = script.filter { !$0.isWhitespace }
        let hasInvariable = squeezed.contains("pInv=") || names.contains("fnInvASRV")
        let hasGamma = names.contains("fnDiscretizeGamma") || names.contains("fnGammaASRV")
        if hasInvariable { add([hasGamma ? invariableSitesAndGamma : invariableSites]) }
        // the Jukes-Cantor matrix for characters that are not molecules is the Mk model
        if names.contains("fnJC"), squeezed.contains("type=\"Standard\"") { add([mk]) }
        return found
    }

    /// What to cite for the model of a Model Tool. (A model that cannot be written as a script
    /// yet, because it is not finished, is searched by the names its variables hold.)
    static func of(_ model: Model) -> [Citation] {
        let folder = FileManager.default.temporaryDirectory
        let script = (try? ModelRevGenerator(model: model, dataDirectory: folder).generate().text)
            ?? model.nodes.compactMap { $0.distribution?.revName }.joined(separator: "\n")
        guard !model.nodes.isEmpty else { return [] }
        return [graphicalModels] + of(revScript: script)
    }

    /// What to cite for how an MCMC Tool samples.
    static func of(_ mcmc: MCMC) -> [Citation] {
        var found: [Citation] = [metropolis, hastings]
        if mcmc.chains > 1 { found += [metropolisCoupling, metropolisCouplingInPhylogenetics] }
        if mcmc.marginal.isEnabled { found += [steppingStone, pathSampling] }
        return found
    }

    /// The citation of the program an alignment method runs (nil for a method without one).
    static func of(_ method: Align.Method) -> Citation? {
        switch method {
        case .clustal: return clustalOmega
        case .mafft: return mafft
        case .muscle: return muscle
        case .tcoffee: return tCoffee
        case .dialign: return dialign
        case .probcons: return probCons
        case .dca: return nil
        }
    }

    /// What to cite for an analysis: the program, and the programs and methods its tools use.
    /// Each citation is listed once, in the order the tools are on the list of the analysis.
    static func of(_ analysis: Analysis) -> [Citation] {
        var found: [Citation] = [revBayes]
        func add(_ citations: Citation?...) {
            for citation in citations.compactMap({ $0 }) where !found.contains(where: { $0.text == citation.text }) { found.append(citation) }
        }
        for tool in analysis.tools {
            switch tool {
            case let align as Align:
                add(Citation.of(align.method))
            case is Parsimony:
                add(paup)
            case let model as Model:
                for citation in Citation.of(model) { add(citation) }
            case let mcmc as MCMC:
                for citation in Citation.of(mcmc) { add(citation) }
            case is HistorySet, is HistorySetSummary:
                add(stochasticMapping, stochasticMappingOfCharacters)
            case is AlignmentSetSummary:
                add(alignmentUncertainty, alignmentMetric)
            default:
                break
            }
        }
        return found
    }

    // MARK: The clipboard

    /// Where a citation is copied to (a test gives one of its own).
    static var pasteboard = NSPasteboard.general

    /// Puts text on the clipboard, in place of what was there.
    static func copy(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    // MARK: Views

    /// A citation with its copy button on the right: the text wraps within `width`.
    static func row(_ citation: Citation, width: CGFloat, small: Bool = true) -> NSView {
        let button = CopyButton(text: citation.text)
        let label = NSTextField(wrappingLabelWithString: citation.text)
        label.font = .systemFont(ofSize: small ? NSFont.smallSystemFontSize : NSFont.systemFontSize)
        label.isSelectable = true
        let labelWidth = width - CopyButton.side - 6
        label.preferredMaxLayoutWidth = labelWidth
        let height = max(label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: labelWidth, height: 10_000)).height ?? 17, CopyButton.side)
        let view = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height.rounded(.up)))
        label.frame = NSRect(x: 0, y: 0, width: labelWidth, height: view.frame.height)
        button.frame = NSRect(x: width - CopyButton.side, y: view.frame.height - CopyButton.side, width: CopyButton.side, height: CopyButton.side)
        view.addSubview(label)
        view.addSubview(button)
        return view
    }

    /// What goes below the message of the information sheet of a tool: the settings of the tool,
    /// if it has any (`above`), and under them a line of introduction and the citations, each
    /// with its copy button.
    static func accessory(_ citations: [Citation], introduction: String, below above: NSView? = nil, width: CGFloat = 420) -> NSView {
        let heading = NSTextField(wrappingLabelWithString: introduction)
        heading.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        heading.textColor = .secondaryLabelColor
        heading.preferredMaxLayoutWidth = width
        let headingHeight = (heading.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 10_000)).height ?? 14).rounded(.up)
        let rows = citations.map { row($0, width: width) }
        let gap: CGFloat = 8
        let total = (above.map { $0.frame.height + 14 } ?? 0) + headingHeight + rows.reduce(0) { $0 + $1.frame.height + gap }
        let view = NSView(frame: NSRect(x: 0, y: 0, width: max(width, above?.frame.width ?? 0), height: total))
        var top = total
        if let above = above {
            top -= above.frame.height
            above.setFrameOrigin(NSPoint(x: 0, y: top))
            view.addSubview(above)
            top -= 14
        }
        top -= headingHeight
        heading.frame = NSRect(x: 0, y: top, width: width, height: headingHeight)
        view.addSubview(heading)
        for row in rows {
            top -= gap + row.frame.height
            row.setFrameOrigin(NSPoint(x: 0, y: top))
            view.addSubview(row)
        }
        return view
    }

    /// The copy buttons in a view and the views inside it, in the order they are found.
    static func copyButtons(in view: NSView?) -> [CopyButton] {
        guard let view = view else { return [] }
        return view.subviews.flatMap { ($0 as? CopyButton).map { [$0] } ?? copyButtons(in: $0) }
    }
}

/// The button that copies text to the clipboard: two sheets of paper, one on the other. When it
/// is pressed it shows a check mark for a moment, so that one sees that the text was copied.
final class CopyButton: NSButton {

    static let side: CGFloat = 22

    /// What the button copies.
    let text: String
    private var restore: DispatchWorkItem?

    init(text: String, toolTip: String = "Copy the citation, to paste it into a manuscript.") {
        self.text = text
        super.init(frame: NSRect(x: 0, y: 0, width: CopyButton.side, height: CopyButton.side))
        isBordered = false
        imagePosition = .imageOnly
        imageScaling = .scaleProportionallyDown
        contentTintColor = .controlAccentColor
        setButtonType(.momentaryChange)
        self.toolTip = toolTip
        setAccessibilityLabel("Copy the citation")
        target = self
        action = #selector(copyText(_:))
        showCopy()
        translatesAutoresizingMaskIntoConstraints = true
    }

    required init?(coder: NSCoder) {
        fatalError("CopyButton is created in code")
    }

    /// Whether the check mark is showing (the text was copied a moment ago).
    private(set) var showsCheck = false

    private func showCopy() {
        image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "Copy")
        showsCheck = false
    }

    @objc func copyText(_ sender: Any?) {
        Citation.copy(text)
        image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: "Copied")
        showsCheck = true
        restore?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.showCopy() }
        restore = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }
}

// MARK: - About RevBayes

/// The About window: the picture of the program, its name and version, what it is, and the paper
/// to cite with a copy button beside it. (The About window of the system cannot hold a button.)
final class AboutWindowController: NSWindowController {

    let citationRow: NSView
    private(set) var copyButton: CopyButton?
    /// The texts above and below the citation.
    let aboveLabel = NSTextField(wrappingLabelWithString: "")
    let belowLabel = NSTextField(wrappingLabelWithString: "")
    let versionLabel = NSTextField(labelWithString: "")

    /// - Parameter credits: the text of the About window (see `AppDelegate.aboutCredits`). The
    ///   citation of the program in it is taken out and shown with its copy button.
    init(credits: NSAttributedString) {
        let width: CGFloat = 380, margin: CGFloat = 24, inner = width - 2 * margin
        citationRow = Citation.row(.revBayes, width: inner)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 400), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = ""
        window.isReleasedWhenClosed = false
        super.init(window: window)
        copyButton = Citation.copyButtons(in: citationRow).first

        let icon = NSImageView()
        icon.image = NSApp.applicationIconImage
        icon.imageScaling = .scaleProportionallyUpOrDown
        let info = Bundle.main.infoDictionary ?? [:]
        let name = NSTextField(labelWithString: info["CFBundleName"] as? String ?? "RevBayes")
        name.font = .boldSystemFont(ofSize: 16)
        versionLabel.stringValue = "Version \(info["CFBundleShortVersionString"] as? String ?? "") (\(info["CFBundleVersion"] as? String ?? ""))"
        versionLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)

        // what is before the citation and what is after it
        let whole = credits.string as NSString
        let place = whole.range(of: Citation.revBayes.text)
        if place.location != NSNotFound {
            aboveLabel.attributedStringValue = AboutWindowController.trimmed(credits.attributedSubstring(from: NSRange(location: 0, length: place.location)))
            belowLabel.attributedStringValue = AboutWindowController.trimmed(credits.attributedSubstring(from: NSRange(location: NSMaxRange(place), length: whole.length - NSMaxRange(place))))
        } else {
            aboveLabel.attributedStringValue = AboutWindowController.trimmed(credits)
        }
        for label in [aboveLabel, belowLabel] {
            label.isSelectable = true
            label.preferredMaxLayoutWidth = inner
        }
        belowLabel.alignment = .center
        let copyright = NSTextField(wrappingLabelWithString: info["NSHumanReadableCopyright"] as? String ?? "")
        copyright.font = .systemFont(ofSize: 10)
        copyright.textColor = .secondaryLabelColor
        copyright.alignment = .center
        copyright.preferredMaxLayoutWidth = inner

        let column = NSStackView(views: [icon, name, versionLabel, aboveLabel, citationRow, belowLabel, copyright])
        column.orientation = .vertical
        column.alignment = .centerX
        column.spacing = 8
        column.setCustomSpacing(14, after: versionLabel)
        column.setCustomSpacing(12, after: citationRow)
        column.edgeInsets = NSEdgeInsets(top: margin, left: margin, bottom: margin, right: margin)
        column.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(column)
        window.contentView = content
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: content.topAnchor),
            column.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            column.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            column.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            content.widthAnchor.constraint(equalToConstant: width),
            icon.widthAnchor.constraint(equalToConstant: 72),
            icon.heightAnchor.constraint(equalToConstant: 72),
            aboveLabel.widthAnchor.constraint(equalToConstant: inner),
            belowLabel.widthAnchor.constraint(equalToConstant: inner),
            copyright.widthAnchor.constraint(equalToConstant: inner),
            citationRow.widthAnchor.constraint(equalToConstant: inner),
            citationRow.heightAnchor.constraint(equalToConstant: citationRow.frame.height),
        ])
        content.layoutSubtreeIfNeeded()
        window.setContentSize(content.fittingSize)
        window.center()
    }

    required init?(coder: NSCoder) {
        fatalError("AboutWindowController is created in code")
    }

    /// A text without the blank lines and spaces at its ends.
    static func trimmed(_ text: NSAttributedString) -> NSAttributedString {
        let string = text.string as NSString
        let kept = CharacterSet.whitespacesAndNewlines.inverted
        let first = string.rangeOfCharacter(from: kept), last = string.rangeOfCharacter(from: kept, options: .backwards)
        guard first.location != NSNotFound else { return NSAttributedString() }
        return text.attributedSubstring(from: NSRange(location: first.location, length: NSMaxRange(last) - first.location))
    }
}

// MARK: - The citations of an analysis

/// A view whose top is where it starts, so that a list in a scroll view begins at its top.
final class FlippedView: NSView {
    override var isFlipped: Bool { return true }
}

/// The window that lists what to cite for an analysis: each citation with its copy button, and
/// a button that copies them all.
final class CitationsWindowController: NSWindowController {

    let citations: [Citation]
    let copyAllButton = NSButton(title: "Copy All", target: nil, action: nil)
    let scrollView = NSScrollView()
    private(set) var rows: [NSView] = []

    /// All the citations as one text, one to a line, in the order of the alphabet.
    static func text(of citations: [Citation]) -> String {
        return citations.map { $0.text }.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }.joined(separator: "\n") + "\n"
    }

    init(citations: [Citation], analysisName: String) {
        self.citations = citations
        let width: CGFloat = 560, margin: CGFloat = 18, inner = width - 2 * margin
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 420), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = analysisName.isEmpty ? "Citations" : "Citations for \(analysisName)"
        window.isReleasedWhenClosed = false
        super.init(window: window)

        let lead = NSTextField(wrappingLabelWithString: "If you publish results of this analysis, cite the program and the programs and methods its tools use. Press the button beside a citation to copy it; you can then paste it into your manuscript. The list is made from the tools of the analysis. It has the common models of substitution, rate variation among sites, tree priors and ways of sampling, but not every model or method: check it against what you did.")
        lead.preferredMaxLayoutWidth = inner
        var views: [NSView] = [lead]
        for citation in citations {
            let name = NSTextField(labelWithString: citation.name)
            name.font = .boldSystemFont(ofSize: NSFont.smallSystemFontSize)
            let row = Citation.row(citation, width: inner, small: false)
            rows.append(row)
            views += [name, row]
        }
        copyAllButton.target = self
        copyAllButton.action = #selector(copyAll(_:))
        copyAllButton.toolTip = "Copy all the citations, one to a line, in the order of the alphabet."

        let column = NSStackView(views: views)
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 4
        column.setCustomSpacing(14, after: lead)
        for row in rows { column.setCustomSpacing(12, after: row) }
        column.edgeInsets = NSEdgeInsets(top: margin, left: margin, bottom: margin, right: margin)
        column.translatesAutoresizingMaskIntoConstraints = false
        // the list scrolls (a long one is taller than the screen); Copy All stays below it
        let list = FlippedView()
        list.translatesAutoresizingMaskIntoConstraints = false
        list.addSubview(column)
        var constraints = [
            column.topAnchor.constraint(equalTo: list.topAnchor),
            column.bottomAnchor.constraint(equalTo: list.bottomAnchor),
            column.leadingAnchor.constraint(equalTo: list.leadingAnchor),
            column.trailingAnchor.constraint(equalTo: list.trailingAnchor),
            list.widthAnchor.constraint(equalToConstant: width),
            lead.widthAnchor.constraint(equalToConstant: inner),
        ]
        for row in rows {
            constraints += [row.widthAnchor.constraint(equalToConstant: inner), row.heightAnchor.constraint(equalToConstant: row.frame.height)]
        }
        NSLayoutConstraint.activate(constraints)
        list.layoutSubtreeIfNeeded()
        let listHeight = list.fittingSize.height
        let shown = min(listHeight, max(((NSScreen.main?.visibleFrame.height ?? 800) - 160).rounded(), 300))
        let bar: CGFloat = 52
        let content = NSView(frame: NSRect(x: 0, y: 0, width: width, height: shown + bar))
        scrollView.frame = NSRect(x: 0, y: bar, width: width, height: shown)
        scrollView.hasVerticalScroller = listHeight > shown
        scrollView.drawsBackground = false
        scrollView.autoresizingMask = [.width, .height]
        scrollView.documentView = list
        list.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor).isActive = true
        list.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor).isActive = true
        copyAllButton.sizeToFit()
        copyAllButton.setFrameOrigin(NSPoint(x: margin, y: (bar - copyAllButton.frame.height) / 2 + 2))
        content.addSubview(scrollView)
        content.addSubview(copyAllButton)
        window.contentView = content
        window.setContentSize(content.frame.size)
        window.center()
    }

    required init?(coder: NSCoder) {
        fatalError("CitationsWindowController is created in code")
    }

    @objc func copyAll(_ sender: Any?) {
        Citation.copy(CitationsWindowController.text(of: citations))
    }
}
