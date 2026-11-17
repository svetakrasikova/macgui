//
//  Align.swift
//  macgui
//
//  Created by Svetlana Krasikova on 5/6/19.
//  Copyright © 2019 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class Align: DataTool {
    
    enum Method: Int {
        case clustal = 0
        case mafft = 1
        case dialign = 2
        case muscle = 3
        case tcoffee = 4
        case dca = 5
        case probcons = 6
    }
    
    override var dataToolType: DataTool.DataToolType {
        return .matrixData
    }
    
    
    var selectedAlignMethod: Int = Method.clustal.rawValue {
        didSet {
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }
    
    var clustalOptions: ClustalOmegaOptions? = ClustalOmegaOptions() {
        didSet {
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }
    
    var mafftOptions: MafftOptions = MafftOptions() {
        didSet {
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }

    var tcoffeeOptions: TCoffeeOptions = TCoffeeOptions() {
        didSet {
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }

    var muscleOptions: MuscleOptions = MuscleOptions() {
        didSet {
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }

    var dialignOptions: DialignOptions = DialignOptions() {
        didSet {
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }

    /// The methods there is a program for, in the order the window of the tool shows them.
    static let methods: [Method] = [.clustal, .mafft, .muscle, .tcoffee, .dialign, .probcons]

    var probconsOptions: ProbconsOptions = ProbconsOptions() {
        didSet {
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }

    /// The options of a method.
    func optionSet(of method: Method) -> AlignmentOptionSet {
        switch method {
        case .mafft: return mafftOptions
        case .muscle: return muscleOptions
        case .tcoffee: return tcoffeeOptions
        case .dialign: return dialignOptions
        case .probcons: return probconsOptions
        default:
            if let options = clustalOptions { return options }
            let options = ClustalOmegaOptions()
            clustalOptions = options
            return options
        }
    }

    /// The options of a method when nothing has been chosen.
    static func defaultOptionSet(of method: Method) -> AlignmentOptionSet {
        switch method {
        case .mafft: return MafftOptions()
        case .muscle: return MuscleOptions()
        case .tcoffee: return TCoffeeOptions()
        case .dialign: return DialignOptions()
        case .probcons: return ProbconsOptions()
        default: return ClustalOmegaOptions()
        }
    }

    /// Give a method other options. (Options of another method's kind are not taken.)
    func setOptionSet(_ options: AlignmentOptionSet, of method: Method) {
        switch (method, options) {
        case (.mafft, let options as MafftOptions): mafftOptions = options
        case (.muscle, let options as MuscleOptions): muscleOptions = options
        case (.tcoffee, let options as TCoffeeOptions): tcoffeeOptions = options
        case (.dialign, let options as DialignOptions): dialignOptions = options
        case (.probcons, let options as ProbconsOptions): probconsOptions = options
        case (.clustal, let options as ClustalOmegaOptions): clustalOptions = options
        default: break
        }
    }

    /// Why the method that is chosen cannot align the sequences the tool holds, if it cannot.
    var methodProblem: String? {
        if method == .probcons, unalignedDataMatrices.contains(where: { $0.dataType != .Protein }) {
            return "PROBCONS aligns protein sequences only. Choose another method for these sequences."
        }
        if !RunAlignment.canRun(method) {
            return "\(Align.title(of: method)) cannot be run on this computer: the program is for a Mac with Apple silicon."
        }
        return nil
    }

    /// The method that is run when this one is chosen: itself, if there is a program for it.
    static func runnable(_ method: Method) -> Method {
        return methods.contains(method) ? method : .clustal
    }

    static func title(of method: Method) -> String {
        switch method {
        case .mafft: return "MAFFT"
        case .tcoffee: return "T-Coffee"
        case .muscle: return "MUSCLE"
        case .dialign: return "DIALIGN"
        case .probcons: return "PROBCONS"
        default: return "Clustal Omega"
        }
    }

    /// The method the tool aligns with.
    var method: Method {
        return Align.runnable(Method(rawValue: selectedAlignMethod) ?? .clustal)
    }

    enum Key: String {
        case clustalOptions, selectedAlignMethod
    }
    
    init(frameOnCanvas: NSRect, analysis: Analysis) {
        super.init(name: ToolType.align.rawValue, frameOnCanvas: frameOnCanvas, analysis: analysis)
        
        let green = Connector(type: ConnectorType.alignedData)
        let blue = Connector(type: ConnectorType.unalignedData)
        inlets = [blue]
        outlets = [green]
    }
    
    
    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        clustalOptions = aDecoder.decodeObject(forKey: Key.clustalOptions.rawValue) as? ClustalOmegaOptions ?? ClustalOmegaOptions()
        selectedAlignMethod = aDecoder.decodeInteger(forKey: Key.selectedAlignMethod.rawValue)
        mafftOptions = aDecoder.decodeObject(forKey: "mafftOptions") as? MafftOptions ?? MafftOptions()
        tcoffeeOptions = aDecoder.decodeObject(forKey: "tcoffeeOptions") as? TCoffeeOptions ?? TCoffeeOptions()
        muscleOptions = aDecoder.decodeObject(forKey: "muscleOptions") as? MuscleOptions ?? MuscleOptions()
        dialignOptions = aDecoder.decodeObject(forKey: "dialignOptions") as? DialignOptions ?? DialignOptions()
        probconsOptions = aDecoder.decodeObject(forKey: "probconsOptions") as? ProbconsOptions ?? ProbconsOptions()
    }
    
    override func encode(with coder: NSCoder) {
        super.encode(with: coder)
        coder.encode(clustalOptions, forKey: Key.clustalOptions.rawValue)
        coder.encode(selectedAlignMethod, forKey: Key.selectedAlignMethod.rawValue)
        coder.encode(mafftOptions, forKey: "mafftOptions")
        coder.encode(tcoffeeOptions, forKey: "tcoffeeOptions")
        coder.encode(muscleOptions, forKey: "muscleOptions")
        coder.encode(dialignOptions, forKey: "dialignOptions")
        coder.encode(probconsOptions, forKey: "probconsOptions")
    }
    
    
    /// The alignment that is being made, if one is.
    private var runningClustal: RunAlignment?

    /// Stop the alignment that is being made, by ending Clustal. The tool keeps what it held.
    func cancel() {
        runningClustal?.stop()
    }

    /// Align the sequences with the method that is chosen, and its options.
    func alignMatrices(_ data: [DataMatrix], finished: ((Bool) -> Void)? = nil) throws {
        
        let clustal = RunAlignment(method: method)
        runningClustal = clustal
        
        self.delegate?.startProgressIndicator()
        
        let completionHandler = {
            
            [unowned self] in
            
            var successfullyReadData: Bool = true
            // an alignment that was stopped is not read: what Clustal left is unfinished
            let wasStopped = clustal.wasStopped
            if self.runningClustal === clustal { self.runningClustal = nil }
            
            DispatchQueue.global(qos: .background).async {
                do {
                    if wasStopped { throw RunBinaryError.noData }
                    // The alignment of each matrix is read from its own file, and is the
                    // matrix it was made from in all but its gaps: it has its name (not
                    // that of the folder Clustal wrote to), and its outgroup, although
                    // Clustal may have put the sequences in another order.
                    var readMatrices: [DataMatrix] = []
                    for output in clustal.outputs {
                        clustal.tidy(output: output.url, of: output.source)
                        guard let matrix = try self.readMatrixDataTask(output.url).first else { throw RunBinaryError.noData }
                        matrix.matrixName = output.source.matrixName
                        matrix.outgroupTaxa = output.source.outgroupTaxa
                        if matrix.outgroup != output.source.outgroup { matrix.outgroupTaxa = output.source.outgroup }
                        readMatrices.append(matrix)
                    }
                    if !readMatrices.isEmpty {
                        DispatchQueue.main.async {
                            self.alignedDataMatrices = readMatrices
                            self.propagateAlignedData(data: readMatrices)
                        }
                        
                    }
                } catch {
                   successfullyReadData = false
                }
                DispatchQueue.main.async {
                    self.delegate?.endProgressIndicator()
                    if !successfullyReadData, finished == nil, !wasStopped {
                        self.runReadDataAlert(informativeText: "Data could not be read")
                    }
                    finished?(successfullyReadData)
                }
            }
            
        }
        
        do {
            let options = RunAlignment.Options(clustal: clustalOptions ?? ClustalOmegaOptions(), mafft: mafftOptions, tcoffee: tcoffeeOptions,
                                               muscle: muscleOptions, dialign: dialignOptions, probcons: probconsOptions)
            try clustal.align(dataMatrices: data, options: options, completion: completionHandler)
        } catch {
            if runningClustal === clustal { runningClustal = nil }
            self.delegate?.endProgressIndicator()
            throw error
        }
    }
    
}
