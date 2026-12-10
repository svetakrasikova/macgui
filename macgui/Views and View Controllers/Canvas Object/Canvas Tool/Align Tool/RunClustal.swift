import Cocoa

/// Runs an alignment program (Clustal Omega, MAFFT, MUSCLE, T-Coffee, DIALIGN or PROBCONS, which
/// are in the bundle of the application) on each of a number of matrices of sequences.
class RunAlignment {

    let method: Align.Method
    var exeDirURL: URL
    var binaryControllers: [BinaryController] = []
    var group: DispatchGroup = DispatchGroup()

    /// The folder of the temporary directory each program works in.
    static func toolName(of method: Align.Method) -> String {
        switch method {
        case .mafft: return ExecutableTool.mafft.rawValue
        case .tcoffee: return ExecutableTool.tcoffee.rawValue
        case .muscle: return ExecutableTool.muscle.rawValue
        case .dialign: return ExecutableTool.dialign.rawValue
        case .probcons: return ExecutableTool.probcons.rawValue
        default: return ExecutableTool.clustal.rawValue
        }
    }

    init(method: Align.Method = .clustal) {
        self.method = Align.runnable(method)
        let name = RunAlignment.toolName(of: self.method)
        FileManager.createExeDirForTool(name)
        exeDirURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(name)
    }

    /// The file the alignment of each matrix is written to, in the order they were given.
    private(set) var outputs: [(source: DataMatrix, url: URL)] = []

    /// The options of every method. The one that is run takes its own.
    struct Options {
        var clustal = ClustalOmegaOptions()
        var mafft = MafftOptions()
        var tcoffee = TCoffeeOptions()
        var muscle = MuscleOptions()
        var dialign = DialignOptions()
        var probcons = ProbconsOptions()
    }

    /// Whether the sequences of the alignments are to be put back in the order they were
    /// given in, when they are read: for a program that has no way of being told to.
    private(set) var restoresInputOrder = false

    /// Whether names that MAFFT marked (a sequence it turned round) are given back as they were.
    private(set) var removesDirectionMarks = false

    /// Make the file of an alignment ready to be read: the names and the order of the
    /// sequences as they were given, where the program changed them and was not to.
    func tidy(output url: URL, of source: DataMatrix) {
        if removesDirectionMarks, let text = try? String(contentsOf: url, encoding: .utf8), text.contains(">_R_") {
            try? text.replacingOccurrences(of: ">_R_", with: ">").write(to: url, atomically: true, encoding: .utf8)
        }
        if restoresInputOrder {
            RunAlignment.reorder(fastaAt: url, like: source.getActiveTaxaNames())
        }
    }

    func align(dataMatrices: [DataMatrix], options: Options, completion: @escaping ()  -> Void ) throws {
        guard !dataMatrices.isEmpty else {
            throw RunBinaryError.noData
        }
        for index in 0..<dataMatrices.count {
            group.enter()
            do {
                try run(dataMatrix: dataMatrices[index], options: options)
            } catch {
                // (the completion waits for every matrix that was entered)
                group.leave()
                throw error
            }
        }
        group.notify(queue: .main) {
            completion()
        }
    }

    /// Whether the alignment was stopped before the program finished it.
    private(set) var wasStopped = false

    /// End the program. The completion of the run is still called.
    func stop() {
        wasStopped = true
        for controller in binaryControllers { controller.stopBinary() }
    }

    /// Where a program of the bundle is, if it is there.
    static func bundled(_ path: String) -> URL? {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent(path),
              FileManager.default.isExecutableFile(atPath: url.path) else { return nil }
        return url
    }

    /// What a program is told of its surroundings: little, and nothing of the user's own settings.
    private func environment(adding more: [String: String]) -> [String: String] {
        let own = ProcessInfo.processInfo.environment
        var environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
                           "HOME": own["HOME"] ?? NSHomeDirectory(),
                           "TMPDIR": own["TMPDIR"] ?? NSTemporaryDirectory()]
        for (key, value) in more { environment[key] = value }
        return environment
    }

    private func run(dataMatrix: DataMatrix, options: Options) throws {
        let clustal = options.clustal, mafft = options.mafft, tcoffee = options.tcoffee

        // The files have plain names, whatever the matrix is called (T-Coffee cannot take a
        // path with a space in it), and are numbered: two matrices can have the same name.
        let number = outputs.count + 1
        let inFile = exeDirURL.appendingPathComponent("sequences_\(number).fasta")
        let outFile = exeDirURL.appendingPathComponent("aligned_\(number).fasta")
        do {
            try dataMatrix.writeFastaFile(dataFileURL: inFile)
        } catch {
            throw RunBinaryError.writeError
        }
        // PROBCONS aligns proteins, and nothing else
        if method == .probcons && dataMatrix.dataType != .Protein { throw RunBinaryError.wrongDataType }
        outputs.append((dataMatrix, outFile))

        let process = BinaryController()
        process.group = self.group
        self.binaryControllers.append(process)

        switch method {
        case .mafft:
            // MAFFT is a script, which runs the programs beside it and writes the alignment to its output
            guard let script = RunAlignment.bundled("Mafft/mafft"),
                  let programs = Bundle.main.resourceURL?.appendingPathComponent("Mafft/libexec") else {
                throw RunBinaryError.launchPathError
            }
            // (a sequence MAFFT turned round is given a name that begins _R_: it gets its own name back)
            removesDirectionMarks = mafft.adjustsDirection
            process.runBinary(binary: "/bin/bash", arguments: [script.path] + mafft.arguments(isNucleotide: [DataType.DNA, DataType.RNA].contains(dataMatrix.dataType) ? true : dataMatrix.dataType == .Protein ? false : nil) + [inFile.path],
                              environment: environment(adding: ["MAFFT_BINARIES": programs.path, "MAFFT_TMPDIR": exeDirURL.path]),
                              directory: exeDirURL, outputFile: outFile)
        case .tcoffee:
            guard let program = RunAlignment.bundled("TCoffee/t_coffee"), RunAlignment.isAppleSilicon else {
                throw RunBinaryError.launchPathError
            }
            guard !exeDirURL.path.contains(" ") else { throw RunBinaryError.writeError }
            // T-Coffee keeps its own files in folders it is told of: here, in the folder it works in
            let own = exeDirURL.appendingPathComponent("t_coffee_files").path
            process.runBinary(binary: program.path,
                              arguments: ["-seq", inFile.path, "-output", "fasta_aln", "-outfile", outFile.path] + tcoffee.arguments + ["-quiet"],
                              environment: environment(adding: ["DIR_4_TCOFFEE": own, "TMP_4_TCOFFEE": own + "/tmp", "CACHE_4_TCOFFEE": own + "/cache",
                                                                "LOCKDIR_4_TCOFFEE": own + "/lock", "PLUGINS_4_TCOFFEE": own + "/plugins",
                                                                "MAX_N_PID_4_TCOFFEE": "99998", "EMAIL_4_TCOFFEE": "none@none.none"]),
                              directory: exeDirURL)
        case .muscle:
            guard let program = RunAlignment.bundled("Muscle/muscle") else { throw RunBinaryError.launchPathError }
            // MUSCLE writes the sequences in the order of its tree: they are put back when they are read
            restoresInputOrder = options.muscle.order == MuscleOptions.Order.input.rawValue
            process.runBinary(binary: program.path, arguments: ["-in", inFile.path, "-out", outFile.path] + options.muscle.arguments + ["-quiet"],
                              environment: environment(adding: [:]), directory: exeDirURL)
        case .dialign:
            guard let program = RunAlignment.bundled("Dialign/dialign-tx"), RunAlignment.isAppleSilicon,
                  let tables = Bundle.main.resourceURL?.appendingPathComponent("Dialign/conf") else {
                throw RunBinaryError.launchPathError
            }
            // DIALIGN takes the sequences for proteins unless it is told they are DNA
            let isNucleotide = [DataType.DNA, DataType.RNA].contains(dataMatrix.dataType)
            process.runBinary(binary: program.path,
                              arguments: options.dialign.typeArguments(isNucleotide: isNucleotide) + options.dialign.arguments + [tables.path, inFile.path, outFile.path],
                              environment: environment(adding: [:]), directory: exeDirURL)
        case .probcons:
            guard let program = RunAlignment.bundled("Probcons/probcons"), RunAlignment.isAppleSilicon else {
                throw RunBinaryError.launchPathError
            }
            // PROBCONS writes the alignment to its output
            process.runBinary(binary: program.path, arguments: options.probcons.arguments + [inFile.path],
                              environment: environment(adding: [:]), directory: exeDirURL, outputFile: outFile)
        default:
            guard let clustalPath = Bundle.main.path(forResource: ExecutableTool.clustal.rawValue, ofType: nil) else {
                throw RunBinaryError.launchPathError
            }
            clustal.addArgs(inFile: inFile.path, outFile: outFile.path)
            process.runBinary(binary: clustalPath, arguments: clustal.args)
        }
    }

    /// Put the sequences of a FASTA file in a given order of their names. (Those with other
    /// names, if there are any, come after, as they were.)
    static func reorder(fastaAt url: URL, like names: [String]) {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        var records: [(name: String, lines: [String])] = []
        for line in text.split(whereSeparator: { $0.isNewline }).map(String.init) {
            if line.hasPrefix(">") {
                records.append((String(line.dropFirst()).trimmingCharacters(in: .whitespaces), [line]))
            } else if !records.isEmpty {
                records[records.count - 1].lines.append(line)
            }
        }
        let place = Dictionary(names.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        let ordered = records.enumerated().sorted { one, other in
            let a = place[one.element.name] ?? names.count + one.offset, b = place[other.element.name] ?? names.count + other.offset
            return a < b
        }
        guard ordered.map({ $0.offset }) != Array(records.indices) else { return }
        let written = ordered.flatMap { $0.element.lines }.joined(separator: "\n") + "\n"
        try? written.write(to: url, atomically: true, encoding: .utf8)
    }

    /// Whether a method can be run on this computer: the programs of T-Coffee, DIALIGN and
    /// PROBCONS in the bundle are for Apple silicon.
    static func canRun(_ method: Align.Method) -> Bool {
        switch method {
        case .tcoffee, .dialign, .probcons: return isAppleSilicon
        default: return true
        }
    }

    static var canRunTCoffee: Bool { return isAppleSilicon }

    /// Whether this is a Mac with Apple silicon.
    static var isAppleSilicon: Bool {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("hw.optional.arm64", &value, &size, nil, 0) == 0 && value == 1
    }
}

// MARK: - Options kept by name

/// The options of a program, which the window of the tool shows as a form: each has a name,
/// and is a whole number (also the place of a choice in a list), a number, yes or no, or text.
protocol AlignmentOptionSet: AnyObject {
    func optionValue(_ key: String) -> Any?
    func setOptionValue(_ value: Any, for key: String)
    /// Options with the same settings, for the window to change without changing these.
    func copiedOptions() -> AlignmentOptionSet
    func sameSettings(as other: AlignmentOptionSet) -> Bool
}

/// Arguments typed by hand, as a program is given them: separated by spaces.
func splitArguments(_ text: String) -> [String] {
    return text.split(whereSeparator: { $0 == " " || $0 == "\t" || $0.isNewline }).map(String.init)
}

/// Options that are kept in a table of values by name. A program's options say what the
/// values are when nothing has been chosen, and what the program is told for them.
@objcMembers
class ProgramOptions: NSObject, NSCoding, AlignmentOptionSet {

    /// The values when nothing has been chosen.
    class var defaults: [String: Any] { return [:] }

    private(set) var values: [String: Any] = [:]

    required override init() {
        super.init()
        values = type(of: self).defaults
    }

    func encode(with coder: NSCoder) {
        coder.encode(values as NSDictionary, forKey: "values")
    }

    required init?(coder: NSCoder) {
        super.init()
        values = type(of: self).defaults
        // (values under names that are no longer options are left behind)
        if let saved = coder.decodeObject(forKey: "values") as? [String: Any] {
            for (key, value) in saved where values[key] != nil { setOptionValue(value, for: key) }
        }
    }

    func optionValue(_ key: String) -> Any? { return values[key] }

    /// A value is kept as the kind of value the option has.
    func setOptionValue(_ value: Any, for key: String) {
        switch values[key] {
        case is Bool: values[key] = (value as? Bool) ?? ((value as? NSNumber)?.boolValue ?? false)
        case is Int: values[key] = (value as? Int) ?? ((value as? NSNumber)?.intValue ?? 0)
        case is Double: values[key] = (value as? Double) ?? ((value as? NSNumber)?.doubleValue ?? 0)
        case is String: values[key] = (value as? String) ?? ""
        default: break
        }
    }

    func int(_ key: String) -> Int { return values[key] as? Int ?? 0 }
    func double(_ key: String) -> Double { return values[key] as? Double ?? 0 }
    func bool(_ key: String) -> Bool { return values[key] as? Bool ?? false }
    func string(_ key: String) -> String { return values[key] as? String ?? "" }

    /// Arguments typed by hand, which are given to the program after those of the options.
    var extraArguments: String {
        get { return string("extraArguments") }
        set { setOptionValue(newValue, for: "extraArguments") }
    }

    func copyOfOptions() -> Self {
        let copy = type(of: self).init()
        copy.values = values
        return copy
    }

    func copiedOptions() -> AlignmentOptionSet { return copyOfOptions() }

    func hasSameSettings(as other: ProgramOptions) -> Bool {
        return type(of: other) == type(of: self) && (values as NSDictionary).isEqual(to: other.values)
    }

    func sameSettings(as other: AlignmentOptionSet) -> Bool {
        return (other as? ProgramOptions).map { hasSameSettings(as: $0) } ?? false
    }
}

// MARK: - The options of MAFFT

class MafftOptions: ProgramOptions {

    /// How MAFFT aligns: from the fastest to the most exact.
    enum Strategy: Int, CaseIterable {
        case auto, fftns2, fftnsi, linsi, ginsi, einsi

        var title: String {
            switch self {
            case .auto: return "Auto (chosen from the size of the data)"
            case .fftns2: return "FFT-NS-2 (fast, progressive)"
            case .fftnsi: return "FFT-NS-i (iterative refinement)"
            case .linsi: return "L-INS-i (accurate, local pairwise)"
            case .ginsi: return "G-INS-i (accurate, global pairwise)"
            case .einsi: return "E-INS-i (accurate, for long unalignable regions)"
            }
        }
    }

    enum Order: Int { case input, aligned }

    static let defaultGapOpening = 1.53
    static let defaultGapExtension = 0.0
    static let sequenceTypes = ["Auto", "Nucleotide", "Amino Acid"]
    static let proteinMatrices: [(title: String, arguments: [String])] = [
        ("BLOSUM62", []), ("BLOSUM30", ["--bl", "30"]), ("BLOSUM45", ["--bl", "45"]), ("BLOSUM80", ["--bl", "80"]),
        ("JTT PAM 100", ["--jtt", "100"]), ("JTT PAM 200", ["--jtt", "200"])]
    static let nucleotideMatrices: [(title: String, arguments: [String])] = [
        ("Kimura PAM 200", []), ("Kimura PAM 20", ["--kimura", "20"]), ("Kimura PAM 1", ["--kimura", "1"])]

    override class var defaults: [String: Any] {
        return ["strategy": Strategy.auto.rawValue, "sequenceType": 0, "order": Order.input.rawValue, "maxIterations": 0,
                "gapOpening": defaultGapOpening, "gapExtension": defaultGapExtension, "proteinMatrix": 0, "nucleotideMatrix": 0,
                "adjustsDirection": false, "leavesGappyRegions": false, "threads": 1, "extraArguments": ""]
    }

    var strategy: Int { get { return int("strategy") } set { setOptionValue(newValue, for: "strategy") } }
    /// The most cycles of iterative refinement. 0 leaves it to the strategy.
    var maxIterations: Int { get { return int("maxIterations") } set { setOptionValue(newValue, for: "maxIterations") } }
    var gapOpening: Double { get { return double("gapOpening") } set { setOptionValue(newValue, for: "gapOpening") } }
    var gapExtension: Double { get { return double("gapExtension") } set { setOptionValue(newValue, for: "gapExtension") } }
    var order: Int { get { return int("order") } set { setOptionValue(newValue, for: "order") } }
    /// Whether sequences that run the other way are turned round (nucleotides).
    var adjustsDirection: Bool { get { return bool("adjustsDirection") } set { setOptionValue(newValue, for: "adjustsDirection") } }

    /// What MAFFT is told, before the file of the sequences, when nothing is known of the data.
    var arguments: [String] { return arguments(isNucleotide: nil) }

    /// What MAFFT is told, before the file of the sequences. `isNucleotide` says what the data
    /// are, if that is known; the kind of sequences that is set in the window goes before it.
    ///
    /// MAFFT has one scoring matrix, and keeps the last it is told (found by running it:
    /// "--bl 80 --kimura 20" scores proteins by JTT at 20 PAM). So only the matrix for the
    /// kind of sequences is told. If the kind is not known, a matrix is told only when one of
    /// the two menus has been changed and the other has not.
    func arguments(isNucleotide: Bool?) -> [String] {
        var args: [String] = []
        let chosen = Strategy(rawValue: strategy) ?? .auto
        func iterations(_ own: Int) -> [String] { return ["--maxiterate", String(maxIterations > 0 ? maxIterations : own)] }
        switch chosen {
        case .auto:
            args += ["--auto"]
            if maxIterations > 0 { args += ["--maxiterate", String(maxIterations)] }
        case .fftns2: args += ["--retree", "2", "--maxiterate", "0"]
        case .fftnsi: args += ["--retree", "2"] + iterations(2)
        case .linsi: args += ["--localpair"] + iterations(1000)
        case .ginsi: args += ["--globalpair"] + iterations(1000)
        case .einsi: args += ["--genafpair"] + iterations(1000)
        }
        // the penalties are given when they are not MAFFT's own
        if abs(gapOpening - MafftOptions.defaultGapOpening) > 1e-9 { args += ["--op", String(gapOpening)] }
        if abs(gapExtension - MafftOptions.defaultGapExtension) > 1e-9 {
            args += ["--ep", String(gapExtension)]
        } else if chosen == .einsi {
            args += ["--ep", "0"]
        }
        switch int("sequenceType") {
        case 1: args += ["--nuc"]
        case 2: args += ["--amino"]
        default: break
        }
        let protein = int("proteinMatrix"), nucleotide = int("nucleotideMatrix")
        let proteinArguments = MafftOptions.proteinMatrices.indices.contains(protein) ? MafftOptions.proteinMatrices[protein].arguments : []
        let nucleotideArguments = MafftOptions.nucleotideMatrices.indices.contains(nucleotide) ? MafftOptions.nucleotideMatrices[nucleotide].arguments : []
        let nucleotides: Bool? = int("sequenceType") == 1 ? true : int("sequenceType") == 2 ? false : isNucleotide
        switch nucleotides {
        case true?: args += nucleotideArguments
        case false?: args += proteinArguments
        case nil: if proteinArguments.isEmpty || nucleotideArguments.isEmpty { args += proteinArguments + nucleotideArguments }
        }
        if adjustsDirection { args += ["--adjustdirection"] }
        if bool("leavesGappyRegions") { args += ["--leavegappyregion"] }
        // (0 threads: as many as MAFFT finds processors)
        if int("threads") != 1 { args += ["--thread", int("threads") <= 0 ? "-1" : String(int("threads"))] }
        args += [order == Order.aligned.rawValue ? "--reorder" : "--inputorder"]
        // the letters as they are in the sequences (MAFFT writes small letters otherwise)
        args += ["--preservecase"]
        return args + splitArguments(extraArguments)
    }
}

// MARK: - The options of T-Coffee

class TCoffeeOptions: ProgramOptions {

    enum Order: Int { case input, aligned }

    static let sequenceTypes = ["Auto", "Protein", "DNA"]
    /// How the pairs of sequences are aligned, from which the alignment of them all is put together.
    static let methods: [(title: String, argument: String?)] = [
        ("Default (pair hidden Markov model)", nil), ("Fast pairwise", "fast_pair"), ("Slow pairwise (accurate)", "slow_pair"),
        ("Local and global pairwise", "lalign_id_pair,slow_pair")]
    static let trees = ["Neighbor Joining", "UPGMA"]

    override class var defaults: [String: Any] {
        return ["order": Order.input.rawValue, "sequenceType": 0, "method": 0, "tree": 0, "gapOpening": 0.0, "gapExtension": 0.0,
                "cores": 0, "extraArguments": ""]
    }

    var order: Int { get { return int("order") } set { setOptionValue(newValue, for: "order") } }

    /// What T-Coffee is told, besides its files.
    var arguments: [String] {
        var args = ["-outorder", order == Order.aligned.rawValue ? "aligned" : "input"]
        switch int("sequenceType") {
        case 1: args += ["-type", "protein"]
        case 2: args += ["-type", "dna"]
        default: break
        }
        if TCoffeeOptions.methods.indices.contains(int("method")), let method = TCoffeeOptions.methods[int("method")].argument {
            args += ["-method", method]
        }
        if int("tree") == 1 { args += ["-tree_mode", "upgma"] }
        // penalties are given as they are thought of (a cost), and passed as T-Coffee takes them (below zero)
        if double("gapOpening") != 0 { args += ["-gapopen", String(-abs(double("gapOpening")))] }
        if double("gapExtension") != 0 { args += ["-gapext", String(-abs(double("gapExtension")))] }
        if int("cores") > 0 { args += ["-n_core", String(int("cores"))] }
        return args + splitArguments(extraArguments)
    }
}

// MARK: - The options of MUSCLE

class MuscleOptions: ProgramOptions {

    enum Order: Int { case input, aligned }

    static let sequenceTypes: [(title: String, argument: String?)] = [("Auto", nil), ("Protein", "protein"), ("DNA", "dna"), ("RNA", "rna")]
    static let clusterings: [(title: String, argument: String?)] = [("UPGMB", nil), ("UPGMA", "upgma"), ("Neighbor Joining", "neighborjoining")]

    override class var defaults: [String: Any] {
        return ["order": Order.input.rawValue, "sequenceType": 0, "maxIterations": 0, "findsDiagonals": false, "clustering": 0,
                "gapOpening": 0.0, "gapExtension": 0.0, "maxHours": 0.0, "extraArguments": ""]
    }

    var order: Int { get { return int("order") } set { setOptionValue(newValue, for: "order") } }
    /// The most iterations. 0 leaves it to MUSCLE (16).
    var maxIterations: Int { get { return int("maxIterations") } set { setOptionValue(newValue, for: "maxIterations") } }
    /// Whether diagonals are looked for first, which is faster for sequences that are much alike.
    var findsDiagonals: Bool { get { return bool("findsDiagonals") } set { setOptionValue(newValue, for: "findsDiagonals") } }

    /// What MUSCLE is told, besides its files. (It has no argument for the order.)
    var arguments: [String] {
        var args: [String] = []
        if MuscleOptions.sequenceTypes.indices.contains(int("sequenceType")), let type = MuscleOptions.sequenceTypes[int("sequenceType")].argument {
            args += ["-seqtype", type]
        }
        if maxIterations > 0 { args += ["-maxiters", String(maxIterations)] }
        if findsDiagonals { args += ["-diags"] }
        if MuscleOptions.clusterings.indices.contains(int("clustering")), let clustering = MuscleOptions.clusterings[int("clustering")].argument {
            args += ["-cluster1", clustering, "-cluster2", clustering]
        }
        // penalties are given as a cost, and passed as MUSCLE takes them (below zero); 0 leaves them to MUSCLE
        if double("gapOpening") != 0 { args += ["-gapopen", String(-abs(double("gapOpening")))] }
        if double("gapExtension") != 0 { args += ["-gapextend", String(-abs(double("gapExtension")))] }
        if double("maxHours") > 0 { args += ["-maxhours", String(double("maxHours"))] }
        return args + splitArguments(extraArguments)
    }
}

// MARK: - The options of DIALIGN

class DialignOptions: ProgramOptions {

    static let sensitivities = ["Full", "Reduced", "Strongly Reduced"]
    static let proteinMatrices: [(title: String, arguments: [String])] = [
        ("BLOSUM", []), ("BLOSUM75", ["-m", "BLOSUM75.scr", "-p", "BLOSUM75.diag_prob_t2"])]

    override class var defaults: [String: Any] {
        return ["sensitivity": 0, "usesOverlapWeights": false, "isFast": false, "proteinMatrix": 0,
                "thresholdWeight": 0.0, "extraArguments": ""]
    }

    /// How ready DIALIGN is to align short stretches that may be alike by chance: 0 (as it
    /// is), 1 or 2 (less, and much less, ready).
    var sensitivity: Int { get { return int("sensitivity") } set { setOptionValue(newValue, for: "sensitivity") } }
    /// Whether overlap weights are calculated: slower, and better for few sequences.
    var usesOverlapWeights: Bool { get { return bool("usesOverlapWeights") } set { setOptionValue(newValue, for: "usesOverlapWeights") } }

    /// What DIALIGN is told of the kind of sequences. It takes them for proteins unless it
    /// is told they are DNA. (It can also compare DNA translated to amino acids, but then
    /// writes the sequences cut to whole codons: that is not offered.)
    func typeArguments(isNucleotide: Bool) -> [String] {
        if isNucleotide { return ["-D"] }
        let matrix = DialignOptions.proteinMatrices.indices.contains(int("proteinMatrix")) ? int("proteinMatrix") : 0
        return DialignOptions.proteinMatrices[matrix].arguments
    }

    /// What DIALIGN is told besides, before its folder of tables and its files.
    var arguments: [String] {
        var args: [String] = []
        if bool("isFast") {
            args += ["-F"]      // (which sets the sensitivity itself)
        } else if (1...2).contains(sensitivity) {
            args += ["-l", String(sensitivity)]
        }
        if usesOverlapWeights { args += ["-o", "1"] }
        if double("thresholdWeight") > 0 { args += ["-r", String(double("thresholdWeight"))] }
        return args + splitArguments(extraArguments)
    }
}

// MARK: - The options of PROBCONS

class ProbconsOptions: ProgramOptions {

    enum Order: Int { case input, aligned }

    static let defaultConsistency = 2
    static let defaultRefinement = 100

    override class var defaults: [String: Any] {
        return ["order": Order.input.rawValue, "consistency": defaultConsistency, "refinement": defaultRefinement, "preTraining": 0,
                "extraArguments": ""]
    }

    var order: Int { get { return int("order") } set { setOptionValue(newValue, for: "order") } }
    /// Passes of the consistency transformation: 0 to 5.
    var consistency: Int { get { return int("consistency") } set { setOptionValue(newValue, for: "consistency") } }
    /// Passes of iterative refinement: 0 to 1000.
    var refinement: Int { get { return int("refinement") } set { setOptionValue(newValue, for: "refinement") } }
    /// Rounds of pre-training on the sequences: 0 to 20.
    var preTraining: Int { get { return int("preTraining") } set { setOptionValue(newValue, for: "preTraining") } }

    /// What PROBCONS is told, before the file of the sequences.
    var arguments: [String] {
        var args: [String] = []
        if consistency != ProbconsOptions.defaultConsistency { args += ["-c", String(min(max(consistency, 0), 5))] }
        if refinement != ProbconsOptions.defaultRefinement { args += ["-ir", String(min(max(refinement, 0), 1000))] }
        if preTraining > 0 { args += ["-pre", String(min(preTraining, 20))] }
        if order == Order.aligned.rawValue { args += ["-a"] }
        return args + splitArguments(extraArguments)
    }
}
