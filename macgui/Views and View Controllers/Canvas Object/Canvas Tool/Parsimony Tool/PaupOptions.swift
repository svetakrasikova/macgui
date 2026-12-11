import Cocoa

@objcMembers
class PaupOptions: NSObject, NSCoding {
    

    // MARK: - Coding Keys

    private enum CodingKeys: String {
        
        case criterion
        case searchMethod
        
        case hsSwap
        case hsKeep
        case hsMulTrees
        case hsReconLimit
        case hsNBest
        case hsRetain
        case hsAllSwap
        case hsUseNonMin
        case hsSteepest
        case hsRearrLimit
        case hsAbortRep
        case hsNChuck
        case hsChuckScore
        case hsNreps
        case hsRandomize
        case hsAddSeq
        case hsHold

      
        case bbKeep
        case bbMulTrees
        case bbUpBound
        case bbAddSeq
        
        case exKeep

        case lsSettings
        
        case dsDistance
        case dsRates
        case dsShape
        case dsPinvar
        case dsRemoveFreq
        case dsEstFreq
        case dsAllSitesMean
        case dsObjective
        case dsSubst
        case dsMissDist
        case dsNegBrLen
        case dsDCollapse
        
        case psStepMatrix
        case psOpt
        case psStepMatrixVal
        

    }
    
    // MARK: - Errors

    enum PaupOptionsError: Error {
    
        case encodingError
        case decodingError
        case noData
    }

    // MARK: - PAUP* Command Options
    
    enum Criteria     : Int, CaseIterable { case parsimony, distance, likelihood }
    /// What the tool has PAUP* do. The first three look for the best tree. The others are the
    /// steps of a session that are not a search: a tree to start from (by neighbor joining, or
    /// by adding the taxa one at a time), and the score of the trees PAUP* holds in memory,
    /// with the estimates of the parameters that go with it.
    enum SearchMethod : Int { case exhaustive, branchAndBound, heuristic, neighborJoining, stepwiseAddition, score }

    /// What the tool does, as the menu of its window says it, in the order of `SearchMethod`.
    static let taskTitles = ["Exhaustive Search", "Branch & Bound Search", "Heuristic Search", "Neighbor-Joining Tree", "Stepwise-Addition Tree", "Score the Trees in Memory"]

    /// Whether the tool looks for the best tree, and so has options of a search to edit.
    var isSearch: Bool { return searchMethod <= SearchMethod.heuristic.rawValue }

    /// Whether the tool works on the trees PAUP* holds in memory: those of the PAUP* Tool
    /// before it in the session.
    var needsTreesInMemory: Bool { return searchMethod == SearchMethod.score.rawValue }

    /// What is shown of a tool that does not search, in place of the options of a search.
    func taskSummary() -> [String] {
        switch SearchMethod(rawValue: searchMethod) {
        case .neighborJoining?:
            return ["Makes one tree by neighbor joining.", "The distances are those of the distance criterion.", "Command: \(searchMethodString())"]
        case .stepwiseAddition?:
            return ["Makes a tree by adding the taxa one at a time.", "The branches are not swapped.", "Command: \(searchMethodString())"]
        case .score?:
            return ["Scores the trees PAUP* holds in memory:", "those of the PAUP* Tool before this one.", "The parameters set to be estimated are estimated.", "Command: \(searchMethodString())"]
        default:
            return []
        }
    }
    enum HSSwap       : Int { case none, nni, spr, tbr }
    enum HSKeep       : String { case no }
    enum HSMulTrees   : Int { case no, yes }
    enum HSRearrLimit : String { case none }
    enum HSReconLimit : String { case infinity, defaultValue = "8" }
    enum HSNBest      : String { case all }
    enum HSRetain     : Int { case no, yes }
    enum HSAllSwap    : Int { case no, yes }
    enum HSUseNonMin  : Int { case no, yes }
    enum HSSteepest   : Int { case no, yes }
    enum HSAbortRep   : Int { case no, yes }
    enum HSChuckScore : String { case no }
    enum HSNChuck     : String { case defaultValue = "0" }
    enum HSNreps      : String { case defaultValue = "10" }
    enum HSRandomize  : Int { case addSeq, trees }
    enum HSAddSeq     : Int { case simple, closest, asIs, random, furthest }
    enum HSHold       : String { case defaultValue = "1" }

   
    enum BBKeep       : String { case no }
    enum BBMulTrees   : Int { case no, yes }
    enum BBUpBound    : String { case defaultValue = "0.0"}
    enum BBAddSeq     : Int { case furthest, asIs, simple, maxMini, kMaxMini }
    
    enum EXKeep       : String { case no }
    
    
    enum DSDistance: Int { case total, mean, abs, P, JC, F81, TajNei, K2P, F84, HKY85,
                                  K3P, TamNei, GTR, logDet, NG86, Upholt, NeiLiSite, NeiLiFrag }
    
    enum DSRates: Int { case equal = 0 , gamma = 1 }
    enum DSPinvar: String { case none }
    enum DSRemoveFreq: Int { case proportional = 0, equal = 1 }
    enum DSEstFreq: Int { case all = 0, constant = 1}
    enum DSAllSitesMean: Int { case yes = 0, no = 1}
    enum DSObjective: Int { case me, lsFit0, lsFit1, lsFit2}
    enum DSSubst: Int { case all, tv, ti, tratio }
    enum DSMissDist: Int { case infer, ignore }
    enum DSNegBrLen: Int { case prohibit, allow, setZero, setAbsVal }
    enum DSDCollapse: Int { case no, yes }
    
    enum PSStepMatrix: Int { case no, yes}
    /// How parsimony places the changes on the tree where more than one placing is as short,
    /// and so how long its branches are: as early as can be (accelerated transformation), as
    /// late as can be (delayed transformation), or so that the f-value is smallest.
    enum PSOpt: Int, CaseIterable { case accTran, delTran, minF }
    
    
    class func getCriteria() -> [String] {
        var criteria: [String] = []
        for c in PaupOptions.Criteria.allCases {
            let caseAsString = String(describing: PaupOptions.Criteria(rawValue: c.rawValue)!)
            criteria.append(caseAsString)
        }
        return criteria
    }
    
    func transformObjectiveFunctionValue() -> String {
        switch dsObjective {
        case DSObjective.me.rawValue: return String(describing: DSObjective(rawValue: dsObjective)!)
        default: return "lsFit"
        }
    }

    // MARK: - PAUP* Command Variables

    var criterion       = Criteria.parsimony.rawValue
    var searchMethod    = SearchMethod.heuristic.rawValue
    /// Whether a heuristic search starts from the trees PAUP* holds in memory, when there are
    /// some: those of the PAUP* Tool before it in the session, or of a tool that gives it trees.
    /// A search that has none to start from makes its own by stepwise addition.
    var hsStartFromMemory = true
    var hsSwap          = HSSwap.tbr.rawValue
    var hsKeep          = HSKeep.no.rawValue
    var hsMulTrees      = HSMulTrees.yes.rawValue
    var hsRearrLimit    = HSRearrLimit.none.rawValue
    var hsReconLimit    = HSReconLimit.defaultValue.rawValue
    var hsNBest         = HSNBest.all.rawValue
    var hsRetain        = HSRetain.no.rawValue
    var hsAllSwap       = HSAllSwap.no.rawValue
    var hsUseNonMin     = HSUseNonMin.no.rawValue
    var hsSteepest      = HSSteepest.no.rawValue
    var hsAbortRep      = HSAbortRep.no.rawValue
    var hsRandomize     = HSRandomize.addSeq.rawValue
    var hsAddSeq        = HSAddSeq.simple.rawValue
    var hsHold          = HSHold.defaultValue.rawValue
    var hsNChuck        = HSNChuck.defaultValue.rawValue
    var hsChuckScore    = HSChuckScore.no.rawValue
    var hsNreps         = HSNreps.defaultValue.rawValue

    var bbKeep          = BBKeep.no.rawValue
    var bbMulTrees      = BBMulTrees.yes.rawValue
    var bbUpBound       = BBUpBound.defaultValue.rawValue
    var bbAddSeq        = BBAddSeq.furthest.rawValue
    
    
    var exKeep          = EXKeep.no.rawValue
    
    /// The settings of the likelihood model that were given a value, each under the keyword
    /// of PAUP* (see PaupLikelihoodSetting). A setting that is not here has its factory value.
    var lsSettings: [String: String] = [:]
    
    var dsDistance      = DSDistance.P.rawValue
    var dsRates         = DSRates.equal.rawValue
    var dsShape: Float  = 0.5
    var dsPinvar        = DSPinvar.none.rawValue
    var dsRemoveFreq    = DSRemoveFreq.proportional.rawValue
    var dsEstFreq       = DSEstFreq.all.rawValue
    var dsAllSitesMean  = DSAllSitesMean.yes.rawValue
    var dsObjective     = DSObjective.lsFit0.rawValue
    var dsSubst         = DSSubst.all.rawValue
    var dsMissDist      = DSMissDist.infer.rawValue
    var dsNegBrLen      = DSNegBrLen.setZero.rawValue
    var dsDCollapse     = DSDCollapse.no.rawValue
    var dsPower: Int? {
        var power: Int?
        switch dsObjective {
        case DSObjective.lsFit0.rawValue: power = 0
        case DSObjective.lsFit1.rawValue: power = 1
        case DSObjective.lsFit2.rawValue: power = 2
        default: break
        }
        return power
    }
    
    var psOpt           = PSOpt.accTran.rawValue
    var psStepMatrix    = PSStepMatrix.no.rawValue
    var psStepMatrixVal = NeucleotideMatrix(vectorVal: [[Double]](repeating: [0.0,0.0,0.0,0.0], count: 4))
    
    
    override init() {
        super.init()
    }
    
    
//    MARK: -- NSCoding
    
    func encode(with coder: NSCoder) {
        
        coder.encode(criterion, forKey: CodingKeys.criterion.rawValue)
        coder.encode(searchMethod, forKey: CodingKeys.searchMethod.rawValue)
        coder.encode(hsStartFromMemory, forKey: "hsStartFromMemory")
        coder.encode(hsSwap, forKey: CodingKeys.hsSwap.rawValue)
        coder.encode(hsKeep, forKey: CodingKeys.hsKeep.rawValue)
        coder.encode(hsMulTrees, forKey: CodingKeys.hsMulTrees.rawValue)
        coder.encode(hsRearrLimit, forKey: CodingKeys.hsRearrLimit.rawValue)
        coder.encode(hsReconLimit, forKey: CodingKeys.hsReconLimit.rawValue)
        coder.encode(hsNBest, forKey: CodingKeys.hsNBest.rawValue)
        coder.encode(hsRetain, forKey: CodingKeys.hsRetain.rawValue)
        coder.encode(hsAllSwap, forKey: CodingKeys.hsAllSwap.rawValue)
        coder.encode(hsUseNonMin, forKey: CodingKeys.hsUseNonMin.rawValue)
        coder.encode(hsSteepest, forKey: CodingKeys.hsSteepest.rawValue)
        coder.encode(hsAbortRep, forKey: CodingKeys.hsAbortRep.rawValue)
        coder.encode(hsRandomize, forKey: CodingKeys.hsRandomize.rawValue)
        coder.encode(hsAddSeq, forKey: CodingKeys.hsAddSeq.rawValue)
        coder.encode(hsHold, forKey: CodingKeys.hsHold.rawValue)
        coder.encode(hsNChuck, forKey: CodingKeys.hsNChuck.rawValue)
        coder.encode(hsChuckScore, forKey: CodingKeys.hsChuckScore.rawValue)
        coder.encode(hsNreps, forKey: CodingKeys.hsNreps.rawValue)
        
        
        coder.encode(bbKeep, forKey: CodingKeys.bbKeep.rawValue)
        coder.encode(bbMulTrees, forKey: CodingKeys.bbMulTrees.rawValue)
        coder.encode(bbUpBound, forKey: CodingKeys.bbUpBound.rawValue)
        coder.encode(bbAddSeq, forKey: CodingKeys.bbAddSeq.rawValue)
        
        coder.encode(exKeep, forKey: CodingKeys.exKeep.rawValue)

        coder.encode(lsSettings as NSDictionary, forKey: CodingKeys.lsSettings.rawValue)
        
        coder.encode(dsDistance, forKey: CodingKeys.dsDistance.rawValue)
        coder.encode(dsRates, forKey: CodingKeys.dsRates.rawValue)
        coder.encode(dsShape, forKey: CodingKeys.dsShape.rawValue)
        coder.encode(dsPinvar, forKey: CodingKeys.dsPinvar.rawValue)
        coder.encode(dsRemoveFreq, forKey: CodingKeys.dsRemoveFreq.rawValue)
        coder.encode(dsEstFreq, forKey: CodingKeys.dsEstFreq.rawValue)
        coder.encode(dsObjective, forKey: CodingKeys.dsObjective.rawValue)
        coder.encode(dsAllSitesMean, forKey: CodingKeys.dsAllSitesMean.rawValue)
        coder.encode(dsSubst, forKey: CodingKeys.dsSubst.rawValue)
        coder.encode(dsMissDist, forKey: CodingKeys.dsMissDist.rawValue)
        coder.encode(dsNegBrLen, forKey: CodingKeys.dsNegBrLen.rawValue)
        coder.encode(dsDCollapse, forKey: CodingKeys.dsDCollapse.rawValue)
        coder.encode(psStepMatrix, forKey: CodingKeys.psStepMatrix.rawValue)
        coder.encode(psOpt, forKey: CodingKeys.psOpt.rawValue)
        coder.encode(psStepMatrixVal, forKey: CodingKeys.psStepMatrixVal.rawValue)

    }
       
    required init?(coder: NSCoder) {
        
        criterion =  coder.decodeInteger(forKey: CodingKeys.criterion.rawValue)
        searchMethod =  coder.decodeInteger(forKey: CodingKeys.searchMethod.rawValue)
        // (a document saved before a search could start from the trees in memory: it does when it can)
        hsStartFromMemory = coder.containsValue(forKey: "hsStartFromMemory") ? coder.decodeBool(forKey: "hsStartFromMemory") : true
        hsSwap =  coder.decodeInteger(forKey: CodingKeys.hsSwap.rawValue)
        hsKeep =  coder.decodeObject(forKey: CodingKeys.hsKeep.rawValue) as? String ?? HSKeep.no.rawValue
        hsMulTrees =  coder.decodeInteger(forKey: CodingKeys.hsMulTrees.rawValue)
        hsRearrLimit  =  coder.decodeObject(forKey: CodingKeys.hsRearrLimit.rawValue) as? String ?? HSRearrLimit.none.rawValue
        hsReconLimit = coder.decodeObject(forKey: CodingKeys.hsReconLimit.rawValue) as? String ?? HSReconLimit.defaultValue.rawValue
        hsNBest  =  coder.decodeObject(forKey: CodingKeys.hsNBest.rawValue) as? String ?? HSNBest.all.rawValue
        hsRetain  =  coder.decodeInteger(forKey: CodingKeys.hsRetain.rawValue)
        hsAllSwap  =  coder.decodeInteger(forKey: CodingKeys.hsAllSwap.rawValue)
        hsUseNonMin  =  coder.decodeInteger(forKey: CodingKeys.hsUseNonMin.rawValue)
        hsSteepest  =  coder.decodeInteger(forKey: CodingKeys.hsSteepest.rawValue)
        hsAbortRep  =  coder.decodeInteger(forKey: CodingKeys.hsAbortRep.rawValue)
        hsRandomize  =  coder.decodeInteger(forKey: CodingKeys.hsRandomize.rawValue)
        hsAddSeq  =  coder.decodeInteger(forKey: CodingKeys.hsAddSeq.rawValue)
        hsHold  =  coder.decodeObject(forKey: CodingKeys.hsHold.rawValue) as? String ?? HSHold.defaultValue.rawValue
        hsNChuck  =  coder.decodeObject(forKey: CodingKeys.hsNChuck.rawValue) as? String ?? HSNChuck.defaultValue.rawValue
        hsChuckScore =  coder.decodeObject(forKey: CodingKeys.hsChuckScore.rawValue) as? String  ?? HSChuckScore.no.rawValue
        hsNreps =  coder.decodeObject(forKey: CodingKeys.hsNreps.rawValue) as? String ?? HSNreps.defaultValue.rawValue
        
        bbKeep =  coder.decodeObject(forKey: CodingKeys.bbKeep.rawValue) as? String ?? BBKeep.no.rawValue
        bbMulTrees =  coder.decodeInteger(forKey: CodingKeys.bbMulTrees.rawValue)
        bbUpBound =   coder.decodeObject(forKey: CodingKeys.bbUpBound.rawValue) as? String ?? BBUpBound.defaultValue.rawValue
        bbAddSeq =  coder.decodeInteger(forKey: CodingKeys.bbAddSeq.rawValue)
        
        exKeep =  coder.decodeObject(forKey: CodingKeys.exKeep.rawValue) as? String ?? EXKeep.no.rawValue
        lsSettings = coder.decodeObject(forKey: CodingKeys.lsSettings.rawValue) as? [String: String] ?? [:]
        
        dsDistance = coder.decodeInteger(forKey: CodingKeys.dsDistance.rawValue)
        dsRates = coder.decodeInteger(forKey: CodingKeys.dsRates.rawValue)
        dsShape = coder.decodeFloat(forKey: CodingKeys.dsShape.rawValue)
        dsPinvar = coder.decodeObject(forKey: CodingKeys.dsPinvar.rawValue) as? String ?? DSPinvar.none.rawValue
        dsRemoveFreq = coder.decodeInteger(forKey: CodingKeys.dsRemoveFreq.rawValue)
        dsEstFreq = coder.decodeInteger(forKey: CodingKeys.dsEstFreq.rawValue)
        dsAllSitesMean = coder.decodeInteger(forKey: CodingKeys.dsAllSitesMean.rawValue)
        
        // (a document saved before the objective was kept has none: it is the one a new tool has)
        dsObjective     = coder.containsValue(forKey: CodingKeys.dsObjective.rawValue) ? coder.decodeInteger(forKey: CodingKeys.dsObjective.rawValue) : DSObjective.lsFit0.rawValue
        dsSubst         = coder.decodeInteger(forKey: CodingKeys.dsSubst.rawValue)
        dsMissDist      = coder.decodeInteger(forKey: CodingKeys.dsMissDist.rawValue)
        dsNegBrLen      = coder.decodeInteger(forKey: CodingKeys.dsNegBrLen.rawValue)
        dsDCollapse     = coder.decodeInteger(forKey: CodingKeys.dsDCollapse.rawValue)
        psStepMatrix    = coder.decodeInteger(forKey: CodingKeys.psStepMatrix.rawValue)
        // (a document from before the setting has none: the first choice, which is that of PAUP*)
        psOpt           = PSOpt(rawValue: coder.decodeInteger(forKey: CodingKeys.psOpt.rawValue))?.rawValue ?? PSOpt.accTran.rawValue
        psStepMatrixVal = coder.decodeObject(forKey: CodingKeys.psStepMatrixVal.rawValue) as? NeucleotideMatrix ?? NeucleotideMatrix(vectorVal: [[Double]](repeating: [0.0,0.0,0.0,0.0], count: 4))
        
        
    }

    func revertToFactorySettings() {
        
        revertSearchToFactorySettings()
        revertCriterionToFactorySettings()
    }
    
    
    func revertSearchToFactorySettings() {
        
        searchMethod    = SearchMethod.heuristic.rawValue
        hsStartFromMemory = true
        hsSwap          = HSSwap.tbr.rawValue
        hsKeep          = HSKeep.no.rawValue
        hsMulTrees      = HSMulTrees.yes.rawValue
        hsRearrLimit    = HSRearrLimit.none.rawValue
        hsReconLimit    = HSReconLimit.defaultValue.rawValue
        hsNBest         = HSNBest.all.rawValue
        hsRetain        = HSRetain.no.rawValue
        hsAllSwap       = HSAllSwap.no.rawValue
        hsUseNonMin     = HSUseNonMin.no.rawValue
        hsSteepest      = HSSteepest.no.rawValue
        hsAbortRep      = HSAbortRep.no.rawValue
        hsRandomize     = HSRandomize.addSeq.rawValue
        hsAddSeq        = HSAddSeq.simple.rawValue
        hsHold          = HSHold.defaultValue.rawValue
        hsNChuck        = HSNChuck.defaultValue.rawValue
        hsChuckScore    = HSChuckScore.no.rawValue
        hsNreps         = HSNreps.defaultValue.rawValue
        bbKeep          = BBKeep.no.rawValue
        bbMulTrees      = BBMulTrees.yes.rawValue
        bbUpBound       = BBUpBound.defaultValue.rawValue
        bbAddSeq        = BBAddSeq.furthest.rawValue
        exKeep          = EXKeep.no.rawValue
    }
    
    
    func revertCriterionToFactorySettings() {
        
        criterion       = Criteria.parsimony.rawValue
        revertParsimonyToFactorySettings()
        revertLikelihoodToFactorySettings()
        revertDistanceToFactorySetting()
        
    }
    
    func revertParsimonyToFactorySettings() {
        
        psStepMatrix    = PSStepMatrix.no.rawValue
        psOpt           = PSOpt.accTran.rawValue
        psStepMatrixVal = NeucleotideMatrix(vectorVal: [[Double]](repeating: [0.0,0.0,0.0,0.0], count: 4))
        
    }
    
    func revertLikelihoodToFactorySettings() {
        
        lsSettings = [:]
    }
    
    func revertDistanceToFactorySetting() {
        
        dsDistance      = DSDistance.P.rawValue
        dsRates         = DSRates.equal.rawValue
        dsShape         = 0.5
        dsPinvar        = DSPinvar.none.rawValue
        dsRemoveFreq    = DSRemoveFreq.proportional.rawValue
        dsEstFreq       = DSEstFreq.all.rawValue
        dsAllSitesMean  = DSAllSitesMean.yes.rawValue
        dsObjective     = DSObjective.lsFit0.rawValue
        dsSubst         = DSSubst.all.rawValue
        dsMissDist      = DSMissDist.infer.rawValue
        dsNegBrLen      = DSNegBrLen.setZero.rawValue
        dsDCollapse     = DSDCollapse.no.rawValue
    }
    
    /// The settings of how PAUP* behaves when it is run by the program, without a criterion.
    static func generalSetString() -> String {
        return "set AutoClose=yes WarnReset=no Increase=auto NotifyBeep=no ErrorBeep=no WarnTSave=no"
    }

    func setString() -> String {
    
        var str : String = PaupOptions.generalSetString()
        str += " Criterion=\(String(describing: Criteria(rawValue: criterion)!));"
        return str
    }
    
    /// The command that sets what the criterion needs. `earlier` are the settings of the PAUP*
    /// Tools before this one in the session, in order: PAUP* still has the model they set.
    func methodsAssumptionsString(after earlier: [PaupOptions] = []) -> String {
        return methodsAssumptionsString(after: earlier, distancePart: .all)
    }

    func methodsAssumptionsString(after earlier: [PaupOptions], distancePart: DistancePart) -> String {
    
        var str : String = ""
        if criterion == Criteria.likelihood.rawValue {
            str += lsetString(after: earlier)
        } else if criterion == Criteria.distance.rawValue {
            str += dsetString(part: distancePart)
        } else {
            str += psetString()
        }
        return str
    }
    
    /// The name PAUP* knows the step matrix of the tool by.
    static let stepMatrixName = "macgui"

    /// Whether the tool asks for parsimony with a step matrix. (PAUP* is given the matrix for
    /// DNA or RNA data only: the four bases are the states of its rows and columns.)
    var asksForStepMatrix: Bool {
        return criterion == Criteria.parsimony.rawValue && psStepMatrix != PSStepMatrix.no.rawValue
    }

    /// The commands that give PAUP* the step matrix and have every character changed by its
    /// costs: the cost of a change from the state of the row to the state of the column.
    /// (PAUP* knows the fourth base of RNA data as u, and does not take t for it.)
    func stepMatrixString(for dataType: DataType = .DNA) -> String {
        let sm = self.psStepMatrixVal
        let rows = [[sm.aa, sm.ac, sm.ag, sm.at], [sm.ca, sm.cc, sm.cg, sm.ct], [sm.ga, sm.gc, sm.gg, sm.gt], [sm.ta, sm.tc, sm.tg, sm.tt]]
        // (a cost that is not 0 or more, in a document saved before the costs were checked, is 0; no change costs nothing)
        let costs = rows.enumerated().map { row, values in
            values.enumerated().map { column, cost in row == column || !cost.isFinite || cost < 0 ? "0" : String(format: "%g", cost) }.joined(separator: " ")
        }
        return "usertype \(PaupOptions.stepMatrixName) stepmatrix=4 a c g \(dataType == .RNA ? "u" : "t") " + costs.joined(separator: " ") + "; ctype \(PaupOptions.stepMatrixName):all;"
    }

    /// The command that has every character changed at the cost of one step again.
    static let noStepMatrixString = "ctype unord:all;"

 
    /// The parts of the distance settings: how the distances between the taxa are calculated
    /// (the measure), and how a tree is judged by them.
    enum DistancePart { case all, measure, tree }

    /// The names of the settings of a part, as the options hold them.
    static func distanceKeys(of part: DistancePart) -> Set<String> {
        let measure: Set<String> = ["dsDistance", "dsRates", "dsShape", "dsPinvar", "dsRemoveFreq", "dsEstFreq", "dsAllSitesMean", "dsSubst", "dsMissDist"]
        let tree: Set<String> = ["dsObjective", "dsPower", "dsNegBrLen", "dsDCollapse"]
        switch part {
        case .all: return measure.union(tree)
        case .measure: return measure
        case .tree: return tree
        }
    }

    // What PAUP* takes with each distance (found by asking PAUP*): it stops at rates that follow
    // a gamma distribution with the distances that are not corrected, and at a count of the
    // transitions or the transversions alone with the distances that do not tell them apart.

    /// Whether the rates can follow a gamma distribution with the distance that is chosen.
    var distanceAllowsGamma: Bool {
        let without: [DSDistance] = [.total, .mean, .abs, .P, .logDet, .Upholt, .NeiLiSite, .NeiLiFrag]
        return !without.map { $0.rawValue }.contains(dsDistance)
    }

    /// Whether the transitions and the transversions can be counted apart with the distance.
    var distanceSeparatesSubstitutions: Bool {
        let without: [DSDistance] = [.total, .mean, .TajNei, .logDet, .Upholt, .NeiLiSite, .NeiLiFrag]
        return !without.map { $0.rawValue }.contains(dsDistance)
    }

    /// The rates PAUP* is told: equal where the distance takes no others.
    var ratesInEffect: Int { return distanceAllowsGamma ? dsRates : DSRates.equal.rawValue }

    /// The substitutions PAUP* is told to count: all of them where the distance takes no others.
    var substitutionsInEffect: Int { return distanceSeparatesSubstitutions ? dsSubst : DSSubst.all.rawValue }

    /// Whether the distances are ratios of transitions to transversions. PAUP* shows and saves
    /// them, and does not make or judge a tree by them.
    var distancesAreRatios: Bool { return substitutionsInEffect == DSSubst.tratio.rawValue }

    func dsetString() -> String { return dsetString(part: .all) }

    func dsetString(part: DistancePart) -> String {
    
        var str : String = "dset"
        if part != .tree {
        str += " distance=\(String(describing: DSDistance(rawValue: dsDistance)!))"
        str += " rates=\(String(describing: DSRates(rawValue: ratesInEffect)!))"
        if ratesInEffect == DSRates.gamma.rawValue {
            str += " shape=\(String(describing: dsShape))"
        }
        if typed("dsPinvar") != DSPinvar.none.rawValue {
            str += " pInvar=\(typed("dsPinvar"))"
            str += " removeFreq=\(String(describing: DSRemoveFreq(rawValue: dsRemoveFreq)!))"
            str += " estFreq=\(String(describing: DSEstFreq(rawValue: dsEstFreq)!))"
        }
        str += " allSitesMean=\(String(describing: DSAllSitesMean(rawValue: dsAllSitesMean)!))"
        }
        if part != .measure {
        str += " objective=\(transformObjectiveFunctionValue())"
        if let dsPower = dsPower {
            str += " power=\(String(describing: dsPower))"
        }
        }
        if part != .tree {
        str += " subst=\(String(describing: DSSubst(rawValue: substitutionsInEffect)!))"
        str += " missDist=\(String(describing: DSMissDist(rawValue: dsMissDist)!))"
        }
        if part != .measure {
        str += " negBrLen=\(String(describing: DSNegBrLen(rawValue: dsNegBrLen)!))"
        str += " dCollapse=\(String(describing: DSDCollapse(rawValue: dsDCollapse)!))"
        }
        str += ";"

        return str
    }

    func psetString() -> String {
    
        // (how the changes are placed on the tree: the branch lengths of the trees follow from it)
        return "pset opt=\(String(describing: PSOpt(rawValue: psOpt) ?? .accTran));"
    }

    /// The command of what the tool does. `treesInMemory` says whether PAUP* holds trees when
    /// it comes to it: a heuristic search then starts from them, if it is set to.
    func searchMethodString(treesInMemory: Bool = false) -> String {
        return searchMethodString(treesInMemory: treesInMemory, criterion: criterion)
    }

    /// The command that has PAUP* print the score of every tree in memory by a criterion, and,
    /// with likelihood, the estimates of the parameters of the model.
    static func scoresString(criterion: Int) -> String {
        if criterion == Criteria.likelihood.rawValue { return "Lscores all;" }
        if criterion == Criteria.distance.rawValue { return "Dscores all;" }
        return "Pscores all;"
    }

    /// (`criterion` is the one PAUP* works by: that of the tool itself, or of the Assumptions
    /// tool before it in the session.)
    func searchMethodString(treesInMemory: Bool, criterion: Int) -> String {
    
        var str : String = ""
        
        if searchMethod == SearchMethod.neighborJoining.rawValue {

            // (neighbor joining makes a tree with branch lengths: PAUP* is asked to give them, and
            // to make a length that comes out below zero zero: a model cannot start from a negative length)
            str += "NJ BrLens=yes NegBrLen=setZero;"

        } else if searchMethod == SearchMethod.stepwiseAddition.rawValue {

            str += "Hsearch Start=stepwise"
            str += " AddSeq=\(String(describing: HSAddSeq(rawValue: hsAddSeq)!))"
            str += " Hold=\(typed("hsHold"))"
            str += " Swap=none NReps=1;"

        } else if searchMethod == SearchMethod.score.rawValue {

            // (the score by the criterion of the tool)
            str += PaupOptions.scoresString(criterion: criterion)

        } else if searchMethod == SearchMethod.exhaustive.rawValue {
        
            str += "Alltrees"
            str +=  " Keep=\(typed("exKeep"))"
            str += ";"
        
        } else if searchMethod == SearchMethod.branchAndBound.rawValue {
        
            str += "Bandb"
            str += " Keep=\(typed("bbKeep"))"
            str += " Multrees=\(String(describing: BBMulTrees(rawValue: bbMulTrees)!))"
            str += " Addseq=\(String(describing: BBAddSeq(rawValue: bbAddSeq)!))"
            str += " Upbound=\(typed("bbUpBound"))"
            str += ";"
            
        } else {
        
            str += "Hsearch"
            str += " Keep=\(typed("hsKeep"))"
            str += " Swap=\(String(describing: HSSwap(rawValue: hsSwap)!))"
            str += " Multrees=\(String(describing: HSMulTrees(rawValue: hsMulTrees)!))"
            str += " RearrLimit=\(typed("hsRearrLimit"))"
            str += " ReconLimit=\(typed("hsReconLimit"))"
            str += " NBest=\(typed("hsNBest"))"
            str += " Retain=\(String(describing: HSRetain(rawValue: hsRetain)!))"
            str += " AllSwap=\(String(describing: HSAllSwap(rawValue: hsAllSwap)!))"
            str += " UseNonMin=\(String(describing: HSUseNonMin(rawValue: hsUseNonMin)!))"
            str += " Steepest=\(String(describing: HSSteepest(rawValue: hsSteepest)!))"
            str += " NChuck=\(typed("hsNChuck"))"
            str += " ChuckScore=\(typed("hsChuckScore"))"
            str += " AbortRep=\(String(describing: HSAbortRep(rawValue: hsAbortRep)!))"
            if treesInMemory && hsStartFromMemory {
                // (the trees to start from are there: none are made by adding taxa, once or many times)
                str += " Start=current"
            } else {
                str += " Start=stepwise"
                str += " NReps=\(typed("hsNreps"))"
                str += " Randomize=\(String(describing: HSRandomize(rawValue: hsRandomize)!))"
                str += " AddSeq=\(String(describing: HSAddSeq(rawValue: hsAddSeq)!))"
                str += " Hold=\(typed("hsHold"))"
            }
            str += ";"
        }
        
        return str
    }
    
    /// The settings of a heuristic search that are of the trees it starts from when it makes
    /// them by adding taxa. They are not used by a search that starts from trees in memory.
    static let settingsOfStartingTrees = ["hsNreps", "hsRandomize", "hsAddSeq", "hsHold"]

    /// (`startsFromMemory`: the search starts from the trees PAUP* holds, so that the settings
    /// of how starting trees are made are not used, and are not listed.)
    func holisticSearchSummary(startsFromMemory: Bool = false) -> [String] {
        var options: [String] = []
        options.append("Keep: \(typed("hsKeep"))")
        options.append("Swap: \(String(describing: HSSwap(rawValue: hsSwap)!))")
        options.append("Multrees: \(String(describing: HSMulTrees(rawValue: hsMulTrees)!))")
        options.append("RearrLimit: \(typed("hsRearrLimit"))")
        options.append("ReconLimit: \(typed("hsReconLimit"))")
        options.append("NBest: \(typed("hsNBest"))")
        options.append("Retain: \(String(describing: HSRetain(rawValue: hsRetain)!))")
        options.append("AllSwap: \(String(describing: HSAllSwap(rawValue: hsAllSwap)!))")
        options.append("UseNonMin: \(String(describing: HSUseNonMin(rawValue: hsUseNonMin)!))")
        options.append("Steepest: \(String(describing: HSSteepest(rawValue: hsSteepest)!))")
        options.append("NChuck: \(typed("hsNChuck"))")
        options.append("ChuckScore: \(typed("hsChuckScore"))")
        options.append("AbortRep: \(String(describing: HSAbortRep(rawValue: hsAbortRep)!))")
        if startsFromMemory {
            options.append("Start: the trees in memory")
            return options
        }
        options.append("NReps: \(typed("hsNreps"))")
        options.append("Randomize: \(String(describing: HSRandomize(rawValue: hsRandomize)!))")
        options.append("AddSeq: \(String(describing: HSAddSeq(rawValue: hsAddSeq)!))")
        options.append("Hold: \(typed("hsHold"))")
        return options
    }
    
    
    func branchAndBoundSearchSummary() -> [String] {
        var options: [String] = []
        options.append("Keep: \(typed("bbKeep"))")
        options.append("Multrees: \(String(describing: BBMulTrees(rawValue: bbMulTrees)!))")
        options.append("Addseq: \(String(describing: BBAddSeq(rawValue: bbAddSeq)!))")
        options.append("Upbound: \(typed("bbUpBound"))")
        return options
    }
    
    func exhaustiveSearchSummary() -> [String] {
        var options: [String] = []
        options.append("Alltrees")
        options.append("Keep: \(typed("exKeep"))")
        return options
    }
    
    func parsimonySummary() -> [String] {
        var options: [String] = []
        options.append("Step matrix: \(String(describing: PSStepMatrix(rawValue: psStepMatrix)!))" + (psStepMatrix != PSStepMatrix.no.rawValue ? " (used with DNA or RNA data)" : ""))
        options.append("Branch lengths: \(String(describing: PSOpt(rawValue: psOpt) ?? .accTran))")
        return options
    }
    
    
    func distanceSummary(part: DistancePart) -> [String] {
        let all = distanceSummary()
        if part == .all { return all }
        let ofTheTree = ["Objective:", "Power:", "NegBrLen:", "DCollapse:"]
        return all.filter { line in ofTheTree.contains { line.hasPrefix($0) } == (part == .tree) }
    }

    func distanceSummary() -> [String] {
        var options: [String] = []
        options.append("Distance: \(String(describing: DSDistance(rawValue: dsDistance)!))")
        options.append("Rates: \(String(describing: DSRates(rawValue: ratesInEffect)!))")
        if dsRates == DSRates.gamma.rawValue {
            options.append("Shape: \(String(describing: dsShape))")
        }
        if typed("dsPinvar") != DSPinvar.none.rawValue {
            options.append("PInvar: \(typed("dsPinvar"))")
            options.append("RemoveFreq: \(String(describing: DSRemoveFreq(rawValue: dsRemoveFreq)!))")
            options.append("EstimatedFreq: \(String(describing: DSEstFreq(rawValue: dsEstFreq)!))")
        }
        options.append("Objective: \(transformObjectiveFunctionValue())")

        if let dsPower = dsPower {
            options.append("Power: \(String(describing: dsPower))")
        }
        
        options.append("Subst: \(String(describing: DSSubst(rawValue: substitutionsInEffect)!))")
        options.append("MissDist: \(String(describing: DSMissDist(rawValue: dsMissDist)!))")
        options.append("NegBrLen: \(String(describing: DSNegBrLen(rawValue: dsNegBrLen)!))")
        options.append("DCollapse: \(String(describing: DSDCollapse(rawValue: dsDCollapse)!))")
        
        return options
    }
}


@objcMembers
class RMatrix: NSObject, NSCoding {

    dynamic var ac: Double
    dynamic var ag: Double
    dynamic var at: Double
    dynamic var cg: Double
    dynamic var ct: Double
    let gt = 1.0

    private enum CodingKeys: String {
        case ac, ag, at, cg, ct, gt
    }

    init(vectorVal: [Double]) {
        ac = vectorVal[0]
        ag = vectorVal[1]
        at = vectorVal[2]
        cg = vectorVal[3]
        ct = vectorVal[4]
    }

    required init?(coder: NSCoder) {

        ac = coder.decodeDouble(forKey: CodingKeys.ac.rawValue)
        ag = coder.decodeDouble(forKey: CodingKeys.ag.rawValue)
        at = coder.decodeDouble(forKey: CodingKeys.at.rawValue)
        cg = coder.decodeDouble(forKey: CodingKeys.cg.rawValue)
        ct = coder.decodeDouble(forKey: CodingKeys.ct.rawValue)
    }


    func encode(with coder: NSCoder) {
        coder.encode(ac, forKey: CodingKeys.ac.rawValue)
        coder.encode(ag, forKey: CodingKeys.ag.rawValue)
        coder.encode(at, forKey: CodingKeys.at.rawValue)
        coder.encode(cg, forKey: CodingKeys.cg.rawValue)
        coder.encode(ct, forKey: CodingKeys.ct.rawValue)
    }



    func stringRepresentation() -> String {
        // PAUP* takes five rates, each as many times the rate of G to T
        let unit = gt > 0 ? gt : 1
        return "(\(ac / unit) \(ag / unit) \(at / unit) \(cg / unit) \(ct / unit))"
    }
}

@objcMembers
class BaseFreq: NSObject, NSCoding {

    dynamic var a: Double
    dynamic var c: Double
    dynamic var g: Double
    dynamic var t: Double {
       return 1 - (a + c + g)
    }

    private enum CodingKeys: String {
        case a, c, g, t
    }

    init(vectorVal: [Double]) {
        a = vectorVal[0]
        c = vectorVal[1]
        g = vectorVal[2]
    }

    required init?(coder: NSCoder) {

        a = coder.decodeDouble(forKey: CodingKeys.a.rawValue)
        c = coder.decodeDouble(forKey: CodingKeys.c.rawValue)
        g = coder.decodeDouble(forKey: CodingKeys.g.rawValue)
    }


    func encode(with coder: NSCoder) {
        coder.encode(a, forKey: CodingKeys.a.rawValue)
        coder.encode(c, forKey: CodingKeys.c.rawValue)
        coder.encode(g, forKey: CodingKeys.g.rawValue)
    }



    func stringRepresentation() -> String {
        // PAUP* takes the frequencies of A, C and G: that of T is what is left
        return "(\(a) \(c) \(g))"
    }

}

@objcMembers
class NeucleotideMatrix : NSObject, NSCoding {
    
    dynamic var aa: Double
    dynamic var ac: Double
    dynamic var ag: Double
    dynamic var at: Double
    dynamic var ca: Double
    dynamic var cc: Double
    dynamic var cg: Double
    dynamic var ct: Double
    dynamic var ga: Double
    dynamic var gc: Double
    dynamic var gg: Double
    dynamic var gt: Double
    dynamic var ta: Double
    dynamic var tc: Double
    dynamic var tg: Double
    dynamic var tt: Double

    private enum CodingKeys: String {
        case aa, ac, ag, at, ca, cc, cg, ct, ga, gc, gg, gt, ta, tc, tg, tt
    }

    init(vectorVal: [[Double]]) {
        aa = vectorVal[0][0]
        ac = vectorVal[0][1]
        ag = vectorVal[0][2]
        at = vectorVal[0][3]
        ca = vectorVal[1][0]
        cc = vectorVal[1][1]
        cg = vectorVal[1][2]
        ct = vectorVal[1][3]
        ga = vectorVal[2][0]
        gc = vectorVal[2][1]
        gg = vectorVal[2][2]
        gt = vectorVal[2][3]
        ta = vectorVal[3][0]
        tc = vectorVal[3][1]
        tg = vectorVal[3][2]
        tt = vectorVal[3][3]
    }

    required init?(coder: NSCoder) {
        
        aa = coder.decodeDouble(forKey: CodingKeys.aa.rawValue)
        ac = coder.decodeDouble(forKey: CodingKeys.ac.rawValue)
        ag = coder.decodeDouble(forKey: CodingKeys.ag.rawValue)
        at = coder.decodeDouble(forKey: CodingKeys.at.rawValue)
        ca = coder.decodeDouble(forKey: CodingKeys.ca.rawValue)
        cc = coder.decodeDouble(forKey: CodingKeys.cc.rawValue)
        cg = coder.decodeDouble(forKey: CodingKeys.cg.rawValue)
        ct = coder.decodeDouble(forKey: CodingKeys.ct.rawValue)
        ga = coder.decodeDouble(forKey: CodingKeys.ga.rawValue)
        gc = coder.decodeDouble(forKey: CodingKeys.gc.rawValue)
        gg = coder.decodeDouble(forKey: CodingKeys.gg.rawValue)
        gt = coder.decodeDouble(forKey: CodingKeys.gt.rawValue)
        ta = coder.decodeDouble(forKey: CodingKeys.ta.rawValue)
        tc = coder.decodeDouble(forKey: CodingKeys.tc.rawValue)
        tg = coder.decodeDouble(forKey: CodingKeys.tg.rawValue)
        tt = coder.decodeDouble(forKey: CodingKeys.tt.rawValue)
    }


    func encode(with coder: NSCoder) {
        coder.encode(aa, forKey: CodingKeys.aa.rawValue)
        coder.encode(ac, forKey: CodingKeys.ac.rawValue)
        coder.encode(ag, forKey: CodingKeys.ag.rawValue)
        coder.encode(at, forKey: CodingKeys.at.rawValue)
        coder.encode(ca, forKey: CodingKeys.ca.rawValue)
        coder.encode(cc, forKey: CodingKeys.cc.rawValue)
        coder.encode(cg, forKey: CodingKeys.cg.rawValue)
        coder.encode(ct, forKey: CodingKeys.ct.rawValue)
        coder.encode(ga, forKey: CodingKeys.ga.rawValue)
        coder.encode(gc, forKey: CodingKeys.gc.rawValue)
        coder.encode(gg, forKey: CodingKeys.gg.rawValue)
        coder.encode(gt, forKey: CodingKeys.gt.rawValue)
        coder.encode(ta, forKey: CodingKeys.ta.rawValue)
        coder.encode(tc, forKey: CodingKeys.tc.rawValue)
        coder.encode(tg, forKey: CodingKeys.tg.rawValue)
        coder.encode(tt, forKey: CodingKeys.tt.rawValue)
    }
  
    /// A cost that is typed is checked when its field is left. A change from a state to
    /// itself costs nothing; a change to another state costs a number that is 0 or more.
    /// What is not such a number is refused, and the field keeps what was typed.
    override func validateValue(_ ioValue: AutoreleasingUnsafeMutablePointer<AnyObject?>, forKey inKey: String) throws {
        let states = ["a", "c", "g", "t"]
        guard inKey.count == 2, let from = inKey.first, let to = inKey.last, states.contains(String(from)), states.contains(String(to)) else {
            return try super.validateValue(ioValue, forKey: inKey)
        }
        var cost: Double? = nil
        if let text = ioValue.pointee as? String { cost = TypedNumber.number(text) }
        else if let number = ioValue.pointee as? NSNumber { cost = number.doubleValue.isFinite ? number.doubleValue : nil }
        let problem: String?
        if from == to { problem = cost == 0 ? nil : "The value must be equal to 0.0" }
        else { problem = (cost ?? -1) >= 0 ? nil : "Enter a number that is 0 or more." }
        if let problem = problem {
            throw NSError(domain: "UserInputValidationErrorDomain", code: 0, userInfo: [NSLocalizedDescriptionKey: problem])
        }
        ioValue.pointee = NSNumber(value: cost ?? 0)
    }

    override func validateValue(_ ioValue: AutoreleasingUnsafeMutablePointer<AnyObject?>, forKeyPath inKeyPath: String) throws {
        if inKeyPath.contains(".") { return try super.validateValue(ioValue, forKeyPath: inKeyPath) }
        try validateValue(ioValue, forKey: inKeyPath)
    }
}
  
  


extension PaupOptions {
    
    override func validateValue(_ ioValue: AutoreleasingUnsafeMutablePointer<AnyObject?>, forKey inKey: String) throws {
        
        let domain = "UserInputValidationErrorDomain"
        let code = 0
        
        // a setting that takes a word or a number: what is typed is tidied, or refused
        if let checked = PaupOptions.checked(ioValue.pointee as? String, forKey: inKey) {
            if let problem = checked.problem {
                throw NSError(domain: domain, code: code, userInfo: [NSLocalizedDescriptionKey: problem])
            }
            ioValue.pointee = checked.value as NSString
            return
        }

        switch inKey {
        
        case CodingKeys.dsShape.rawValue:
            // the shape of the gamma distribution: a number above 0, in digits. (What is not a
            // number would be stored as 0.)
            var shape: Double? = nil
            if let text = ioValue.pointee as? String { shape = TypedNumber.number(text) }
            else if let number = ioValue.pointee as? NSNumber { shape = number.doubleValue }
            guard let valid = shape, valid > 0, Float(valid).isFinite, Float(valid) > 0 else {
                throw NSError(domain: domain, code: code, userInfo: [NSLocalizedDescriptionKey: "Enter a number above 0."])
            }
            ioValue.pointee = NSNumber(value: Float(valid))

        default: break
        }
    }
}




// MARK: - Settings that are typed

/// What may be typed for a setting of a search (and for the proportion of invariable sites of
/// the distances): a word, or a number that is not below a least value. PAUP* is given what is
/// typed as it is, so that what PAUP* would not read is refused when it is typed.
struct PaupTypedRule {
    /// The word that may be typed in place of a number, if there is one.
    var word: String? = nil
    /// Other spellings of the word that are taken for it.
    var otherWords: [String] = []
    /// Whether the number is a whole number.
    var isWhole = true
    /// The least the number may be.
    var lowest = 1.0
    /// What the number has to be below, if anything.
    var below: Double? = nil
    /// The value PAUP* starts with: what PAUP* is told when what the options hold is not valid.
    let factory: String

    /// What may be typed, in words.
    var hint: String {
        func plain(_ value: Double) -> String { return value == value.rounded() ? String(Int(value)) : String(value) }
        var number = (isWhole ? "a whole number" : "a number") + " that is \(plain(lowest)) or more"
        if let below = below { number = "a number from \(plain(lowest)) to less than \(plain(below))" }
        if let word = word { return "Enter \(word), or \(number)." }
        return "Enter \(number)."
    }
}

extension PaupOptions {

    static let typedRules: [String: PaupTypedRule] = [
        "hsKeep": PaupTypedRule(word: "no", isWhole: false, lowest: 0, factory: "no"),
        "bbKeep": PaupTypedRule(word: "no", isWhole: false, lowest: 0, factory: "no"),
        "exKeep": PaupTypedRule(word: "no", isWhole: false, lowest: 0, factory: "no"),
        "hsRearrLimit": PaupTypedRule(word: "none", otherWords: ["no"], factory: "none"),
        "hsReconLimit": PaupTypedRule(word: "infinity", otherWords: ["inf"], factory: "8"),
        "hsNBest": PaupTypedRule(word: "all", factory: "all"),
        "hsNChuck": PaupTypedRule(lowest: 0, factory: "0"),
        "hsChuckScore": PaupTypedRule(word: "no", isWhole: false, lowest: 0, factory: "no"),
        "hsNreps": PaupTypedRule(factory: "10"),
        "hsHold": PaupTypedRule(word: "no", factory: "1"),
        "bbUpBound": PaupTypedRule(isWhole: false, lowest: 0, factory: "0.0"),
        "dsPinvar": PaupTypedRule(word: "none", otherWords: ["no"], isWhole: false, lowest: 0, below: 1, factory: "none"),
    ]

    /// What is typed for a setting, tidied (without spaces at its ends, the word as PAUP* spells
    /// it), or why it cannot be taken. Nil for a setting that is not one of those typed.
    static func checked(_ text: String?, forKey key: String) -> (value: String, problem: String?)? {
        guard let rule = typedRules[key] else { return nil }
        var typed = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if let word = rule.word, ([word] + rule.otherWords).contains(typed.lowercased()) { return (word, nil) }
        // (digits only: Double and Int would also read "0x10", "inf" and "nan")
        let pattern = rule.isWhole ? "^[0-9]+$" : #"^([0-9]+\.?[0-9]*|\.[0-9]+)([eE][-+]?[0-9]+)?$"#
        guard typed.range(of: pattern, options: .regularExpression) != nil, let number = Double(typed), number.isFinite,
              number >= rule.lowest, rule.below.map({ number < $0 }) ?? true else { return (typed, rule.hint) }
        if rule.isWhole {
            guard let whole = Int(typed) else { return (typed, rule.hint) }
            typed = String(whole)
        } else if typed.hasSuffix(".") {
            typed.removeLast()
        }
        return (typed, nil)
    }

    /// What PAUP* is told for a typed setting: what the options hold, or the value PAUP* starts
    /// with when that is not valid (in a document that was saved before what is typed was checked).
    func typed(_ key: String) -> String {
        guard let rule = PaupOptions.typedRules[key] else { return "" }
        guard let checked = PaupOptions.checked(value(forKey: key) as? String, forKey: key), checked.problem == nil else { return rule.factory }
        return checked.value
    }
}




// MARK: - The likelihood model

/// One setting of the likelihood model of PAUP*: an option of its `lset` command.
///
/// Every setting is a keyword and a value. The value is kept in `PaupOptions.lsSettings` under
/// the keyword. A setting that takes either a word or something typed (a number, a list of
/// numbers, a name) keeps the word under the keyword and what was typed under the keyword
/// followed by "#"; the word is "#" when what was typed is the value.
struct PaupLikelihoodSetting {

    enum Kind {
        /// one of a list of words
        case choice
        /// yes or no
        case flag
        /// a number that is typed
        case number
        /// text that is typed
        case text
        /// one of a list of words, or something typed
        case choiceOrValue
        /// one of a list of words, some of which are followed by a name
        case choiceOrName
    }

    /// The word that stands for "what was typed" in a setting that takes a word or a value.
    static let typed = "#"

    /// The keyword, as PAUP* spells it.
    let key: String
    /// What the setting is, in plain words.
    let label: String
    let kind: Kind
    /// The words to choose from: what PAUP* is told, and what the user reads.
    var choices: [(value: String, title: String)] = []
    /// The value PAUP* starts with.
    let factory: String
    /// What is typed, when PAUP* starts with a typed value.
    var factoryTyped = ""
    /// The names of the numbers, when a list of a fixed length is typed.
    var elements: [String] = []
    /// The name of the number that is not typed, when the numbers of the list and it add up
    /// to 1 (the frequency of the last base). It is shown, and cannot be changed.
    var remainder = ""
    /// Whether a list of any length is typed into one field.
    var isList = false
    /// Whether the value is written in parentheses although it is not a list of numbers.
    var isParenthesized = false
    /// Whether what is typed is something other than numbers.
    var isFree = false
    /// Whether the number is a whole number.
    var isWhole = false
    /// The choices that are followed by a name.
    var named: [String] = []
    /// Whether the setting is used, given the others. Nil means always.
    var applies: ((PaupOptions) -> Bool)? = nil
    /// When the setting is used, for a setting that is not always.
    var usedWhen = ""

    var typedKey: String { return key + PaupLikelihoodSetting.typed }

    /// The settings, in the groups they are shown in.
    ///
    /// The value "previous", which PAUP* takes for several settings, is left out: it means
    /// the value of the last estimate, and a search is a run of PAUP* of its own, which has
    /// none. ("acctran" is how PAUP* 4a168 wants acctranRog spelled.)
    static let groups: [(title: String, settings: [PaupLikelihoodSetting])] = [
        ("Substitution Model", [
            PaupLikelihoodSetting(key: "NST", label: "Substitution types", kind: .choice,
                                  choices: words("1:1, all rates equal", "2:2, transitions and transversions", "6:6, general time reversible"), factory: "2"),
            PaupLikelihoodSetting(key: "variant", label: "Two-type variant", kind: .choice, choices: words("HKY", "F84"), factory: "HKY",
                                  applies: { $0.likelihood("NST") == "2" }, usedWhen: "Used with 2 substitution types."),
            PaupLikelihoodSetting(key: "tratio", label: "Transition/transversion ratio", kind: .choiceOrValue, choices: estimatePreviousOrValue, factory: typed, factoryTyped: "2",
                                  applies: { $0.likelihood("NST") == "2" }, usedWhen: "Used with 2 substitution types."),
            PaupLikelihoodSetting(key: "rmatrix", label: "Rate matrix", kind: .choiceOrValue, choices: words("estimate:Estimate", "previous:Previous", "#:Values"), factory: typed, factoryTyped: "1 1 1 1 1",
                                  elements: ["AC", "AG", "AT", "CG", "CT"],
                                  applies: { $0.likelihood("NST") == "6" }, usedWhen: "Used with 6 substitution types."),
            PaupLikelihoodSetting(key: "rclass", label: "Rate classes", kind: .text, factory: "abcdef", isParenthesized: true, isFree: true,
                                  applies: { $0.likelihood("NST") == "6" && $0.likelihood("rmatrix") == "estimate" },
                                  usedWhen: "Used with 6 substitution types, when the rate matrix is estimated."),
            PaupLikelihoodSetting(key: "baseFreq", label: "Base frequencies", kind: .choiceOrValue,
                                  choices: words("empirical:Empirical", "equal:Equal", "estimate:Estimate", "previous:Previous", "#:Values"), factory: "empirical", factoryTyped: "0.25 0.25 0.25",
                                  elements: ["A", "C", "G"], remainder: "T"),
            PaupLikelihoodSetting(key: "showQMatrix", label: "Show the Q matrix", kind: .flag, factory: "no"),
        ]),
        ("Rate Variation", [
            PaupLikelihoodSetting(key: "rates", label: "Rates among sites", kind: .choice, choices: words("equal:Equal", "gamma:Gamma", "siteSpec:Site specific"), factory: "equal"),
            PaupLikelihoodSetting(key: "shape", label: "Gamma shape", kind: .choiceOrValue, choices: estimatePreviousOrValue, factory: typed, factoryTyped: "0.5",
                                  applies: { $0.likelihood("rates") == "gamma" }, usedWhen: "Used with gamma rates."),
            PaupLikelihoodSetting(key: "ncat", label: "Rate categories", kind: .number, factory: "4", isWhole: true,
                                  applies: { $0.likelihood("rates") == "gamma" }, usedWhen: "Used with gamma rates."),
            PaupLikelihoodSetting(key: "repRate", label: "Rate of a category", kind: .choice, choices: words("mean:Mean", "median:Median"), factory: "mean",
                                  applies: { $0.likelihood("rates") == "gamma" }, usedWhen: "Used with gamma rates."),
            PaupLikelihoodSetting(key: "pinvar", label: "Proportion of invariable sites", kind: .choiceOrValue, choices: estimatePreviousOrValue, factory: typed, factoryTyped: "0"),
            PaupLikelihoodSetting(key: "siteRates", label: "Site-specific rates from", kind: .choiceOrName,
                                  choices: words("none:None", "partition:Character partition", "rateset:Rate set"), factory: "none", isFree: true,
                                  named: ["partition", "rateset"],
                                  applies: { $0.likelihood("rates") == "siteSpec" }, usedWhen: "Used with site-specific rates."),
            PaupLikelihoodSetting(key: "gRateScale", label: "Gamma rate scale", kind: .choiceOrValue, choices: estimatePreviousOrValue, factory: typed, factoryTyped: "1"),
        ]),
        ("Model Partition", [
            PaupLikelihoodSetting(key: "mpartition", label: "Model partition", kind: .text, factory: "", isFree: true),
            PaupLikelihoodSetting(key: "modelRates", label: "Rates of the subsets", kind: .choice,
                                  choices: words("none:None", "estimate:Estimate", "previous:Previous", "equal:Equal"), factory: "none",
                                  applies: { $0.likelihood("mpartition") != "" }, usedWhen: "Used when a model partition is named."),
        ]),
        ("Amino Acid Data", [
            PaupLikelihoodSetting(key: "aaFreq", label: "Amino acid frequencies", kind: .choiceOrValue,
                                  choices: words("empirical:Empirical", "equal:Equal", "estimate:Estimate", "previous:Previous", "Intrinsic:Intrinsic to the matrix", "#:Values"),
                                  factory: "empirical", isList: true),
            PaupLikelihoodSetting(key: "aaRMatrix", label: "Amino acid rate matrix", kind: .choiceOrValue,
                                  choices: words("JTT", "JTTPAML", "PAM", "MTrev24", "WAG", "WAGstar", "LG", "oneST:One rate", "estimate:Estimate", "previous:Previous", "#:Values"),
                                  factory: "JTT", isList: true),
        ]),
        ("Standard Data", [
            PaupLikelihoodSetting(key: "mkStateSpace", label: "State space", kind: .choice, choices: words("variable:Variable", "fixed:Fixed"), factory: "variable"),
            PaupLikelihoodSetting(key: "genFreq", label: "State frequencies", kind: .choiceOrValue,
                                  choices: words("empirical:Empirical", "equal:Equal", "estimate:Estimate", "previous:Previous", "#:Values"), factory: "empirical", isList: true),
            PaupLikelihoodSetting(key: "genRmatrix", label: "Rate matrix", kind: .choiceOrValue,
                                  choices: words("oneST:One rate", "estimate:Estimate", "previous:Previous", "#:Values"), factory: "oneST", isList: true),
            PaupLikelihoodSetting(key: "genRclass", label: "Rate classes", kind: .text, factory: "", isParenthesized: true, isFree: true),
            PaupLikelihoodSetting(key: "condVar", label: "Condition on variable characters", kind: .choice, choices: words("auto:Automatic", "no:No", "yes:Yes"), factory: "auto"),
        ]),
        ("Branch Lengths and Clock", [
            PaupLikelihoodSetting(key: "clock", label: "Enforce a molecular clock", kind: .flag, factory: "no"),
            PaupLikelihoodSetting(key: "paramClock", label: "Clock parameterization", kind: .choice, choices: words("Thorne", "relAge:Relative ages", "Rambaut"), factory: "Thorne",
                                  applies: { $0.likelihood("clock") == "yes" }, usedWhen: "Used with a molecular clock."),
            PaupLikelihoodSetting(key: "userBrLens", label: "Use the branch lengths of the tree", kind: .flag, factory: "no"),
            PaupLikelihoodSetting(key: "initBrLen", label: "Initial branch lengths", kind: .choiceOrValue,
                                  choices: words("rogers:Rogers", "acctran:Acctran and Rogers", "LS:Least squares", "#:Value"), factory: "rogers", factoryTyped: "0.1"),
            PaupLikelihoodSetting(key: "startVals", label: "Starting values", kind: .choice, choices: words("parsApprox:Parsimony approximation", "arbitrary:Arbitrary"), factory: "parsApprox"),
            PaupLikelihoodSetting(key: "mlDistforLS", label: "Likelihood distances for least squares", kind: .flag, factory: "no"),
            PaupLikelihoodSetting(key: "lCollapse", label: "Collapse zero-length branches", kind: .flag, factory: "yes"),
            PaupLikelihoodSetting(key: "zeroLenTest", label: "Test for zero-length branches", kind: .choice, choices: words("no:No", "full:Full", "crude:Crude"), factory: "no"),
        ]),
        ("Optimization", [
            PaupLikelihoodSetting(key: "optimizer", label: "Optimizer", kind: .choice, choices: words("Praxis", "LBFGS"), factory: "Praxis"),
            PaupLikelihoodSetting(key: "blopt", label: "Branch-length optimizer", kind: .choice,
                                  choices: words("newton1D:Newton, one at a time", "brent1D:Brent, one at a time", "multiDim:All at once"), factory: "newton1D"),
            PaupLikelihoodSetting(key: "maxPass", label: "Maximum passes", kind: .number, factory: "20", isWhole: true),
            PaupLikelihoodSetting(key: "spToler", label: "Single-precision tolerance", kind: .number, factory: "1e-07"),
            PaupLikelihoodSetting(key: "dpToler", label: "Double-precision tolerance", kind: .number, factory: "1e-10"),
            PaupLikelihoodSetting(key: "approxLim", label: "Approximation limit", kind: .choiceOrValue, choices: words("none:None", "#:Value"), factory: typed, factoryTyped: "5"),
            PaupLikelihoodSetting(key: "adjustAppLim", label: "Adjust the approximation limit", kind: .flag, factory: "yes"),
            PaupLikelihoodSetting(key: "fastStep", label: "Fast stepwise addition", kind: .flag, factory: "yes"),
            PaupLikelihoodSetting(key: "logIter", label: "Log the iterations", kind: .flag, factory: "no"),
        ]),
        ("Ancestral States and Output", [
            PaupLikelihoodSetting(key: "recon", label: "Reconstruction", kind: .choice, choices: words("marginal:Marginal", "joint:Joint"), factory: "marginal"),
            PaupLikelihoodSetting(key: "allProbs", label: "Show all state probabilities", kind: .flag, factory: "no"),
            PaupLikelihoodSetting(key: "scoreDigits", label: "Digits in the score", kind: .choiceOrValue, choices: words("auto:Automatic", "#:Value"), factory: "auto", factoryTyped: "5", isWhole: true),
        ]),
        ("Computation", [
            PaupLikelihoodSetting(key: "precision", label: "Precision", kind: .choice, choices: words("single:Single", "double:Double"), factory: "single"),
            PaupLikelihoodSetting(key: "vectorize", label: "Vectorize", kind: .flag, factory: "yes"),
            PaupLikelihoodSetting(key: "nthreads", label: "Threads", kind: .choiceOrValue, choices: words("auto:Automatic", "#:Value"), factory: typed, factoryTyped: "1", isWhole: true),
            PaupLikelihoodSetting(key: "clRescale", label: "Rescaling threshold", kind: .number, factory: "1e-20"),
            PaupLikelihoodSetting(key: "useBeagle", label: "Use BEAGLE", kind: .choiceOrValue, choices: words("no:No", "CPU", "GPU", "#:Resource number"), factory: "no", factoryTyped: "0", isWhole: true),
            PaupLikelihoodSetting(key: "invarSiteMem", label: "Invariable-site memory", kind: .choice, choices: words("compact:Compact", "fullStore:Full store"), factory: "compact",
                                  applies: { $0.likelihood("useBeagle") != "no" }, usedWhen: "Used with BEAGLE."),
        ]),
    ]

    /// Every setting, in the order of the groups.
    static let all: [PaupLikelihoodSetting] = groups.flatMap { $0.settings }

    /// The setting with a keyword.
    static let byKey: [String: PaupLikelihoodSetting] = Dictionary(uniqueKeysWithValues: all.map { ($0.key, $0) })

    private static let estimateOrValue = words("estimate:Estimate", "#:Value")
    private static let estimatePreviousOrValue = words("estimate:Estimate", "previous:Previous", "#:Value")

    /// The choice that takes the value PAUP* estimated last: the estimate of a PAUP* Tool
    /// earlier in the session.
    static let previous = "previous"

    /// Whether the setting can be given the value PAUP* estimated last.
    var takesPrevious: Bool { return choices.contains { $0.value == PaupLikelihoodSetting.previous } }

    /// Choices from "value:Title"; a word without a colon is its own title.
    private static func words(_ items: String...) -> [(value: String, title: String)] {
        return items.map { item in
            guard let colon = item.firstIndex(of: ":") else { return (item, item) }
            return (String(item[..<colon]), String(item[item.index(after: colon)...]))
        }
    }

    /// What is wrong with something typed for this setting, or nil.
    /// What is left of 1 after the numbers that were typed, as it is shown; nil when they are
    /// not all numbers.
    func remainderText(ofTyped text: String) -> String? {
        let numbers = text.split(separator: " ").compactMap { Double($0) }
        guard !remainder.isEmpty, numbers.count == elements.count else { return nil }
        let left = (1 - numbers.reduce(0, +)) * 1e6
        return String(format: "%g", left.rounded() / 1e6)
    }

    /// The numbers a setting may be given: not below `lowest` (or, with `above`, more than it),
    /// and less than `below` where there is one. A setting that is not here takes any number.
    static let ranges: [String: (lowest: Double, above: Bool, below: Double?)] = [
        "tratio": (0, true, nil), "rmatrix": (0, false, nil), "baseFreq": (0, true, 1),
        "shape": (0, true, nil), "ncat": (1, false, nil), "pinvar": (0, false, 1), "gRateScale": (0, true, nil),
        "initBrLen": (0, true, nil), "maxPass": (1, false, nil), "spToler": (0, true, nil), "dpToler": (0, true, nil),
        "approxLim": (0, false, nil), "scoreDigits": (0, false, nil), "nthreads": (1, false, nil),
        "clRescale": (0, true, nil), "useBeagle": (0, false, nil),
    ]

    /// The numbers the setting may be given, in words: "a number above 0", "a whole number that is 1 or more".
    var rangeInWords: String? {
        guard let range = PaupLikelihoodSetting.ranges[key] else { return nil }
        func plain(_ value: Double) -> String { return value == value.rounded() ? String(Int(value)) : String(value) }
        let number = isWhole ? "a whole number" : "a number"
        if let below = range.below {
            return range.above ? "\(number) above \(plain(range.lowest)) and less than \(plain(below))" : "\(number) from \(plain(range.lowest)) to less than \(plain(below))"
        }
        return range.above ? "\(number) above \(plain(range.lowest))" : "\(number) that is \(plain(range.lowest)) or more"
    }

    /// Why what is typed for the setting cannot be taken, if it cannot: it is not a number (a
    /// whole number, where the setting is one), or it is a number the setting may not be given.
    func problem(withTyped text: String) -> String? {
        if isFree || isList { return nil }
        // (in digits: Double would also read "0x10", "inf" and "nan")
        let pattern = isWhole ? "^-?[0-9]+$" : #"^-?([0-9]+\.?[0-9]*|\.[0-9]+)([eE][-+]?[0-9]+)?$"#
        func number(_ part: String) -> Double? {
            guard part.range(of: pattern, options: .regularExpression) != nil, let value = Double(part), value.isFinite else { return nil }
            if isWhole && Int(part) == nil { return nil }
            return value
        }
        func isInRange(_ value: Double) -> Bool {
            guard let range = PaupLikelihoodSetting.ranges[key] else { return true }
            if range.above ? value <= range.lowest : value < range.lowest { return false }
            return range.below.map { value < $0 } ?? true
        }
        if !elements.isEmpty {
            let parts = text.split(separator: " ").map(String.init)
            let values = parts.compactMap(number)
            guard parts.count == elements.count, values.count == parts.count else { return "Enter a number in each field." }
            if !values.allSatisfy(isInRange), let words = rangeInWords { return "Enter \(words) in each field." }
            return nil
        }
        guard let value = number(text) else { return isWhole ? "Enter a whole number." : "Enter a number." }
        if !isInRange(value), let words = rangeInWords { return "Enter \(words)." }
        return nil
    }

    /// Whether the numbers typed for the setting leave nothing for the one that is not typed
    /// (the frequency of the last base): they add up to 1 or more.
    func leavesNoRemainder(_ text: String) -> Bool {
        guard !remainder.isEmpty else { return false }
        let values = text.split(separator: " ").compactMap { Double($0) }
        return values.count == elements.count && values.reduce(0, +) > 1 - 5e-7
    }
}

extension PaupOptions {

    /// What is wrong with the numbers of the likelihood model that are typed, among the
    /// settings that are used: for a document saved before what is typed was checked, and
    /// for frequencies that are typed one at a time and do not yet add up to less than 1.
    func likelihoodProblems() -> [String] {
        guard criterion == Criteria.likelihood.rawValue else { return [] }
        var problems: [String] = []
        for setting in PaupLikelihoodSetting.all where likelihoodApplies(setting) && !likelihoodIsIncomplete(setting) {
            var typed: String? = nil
            if setting.kind == .number { typed = likelihood(setting.key) }
            if setting.kind == .choiceOrValue, likelihood(setting.key) == PaupLikelihoodSetting.typed { typed = likelihoodTyped(setting.key) }
            guard let text = typed else { continue }
            if let problem = setting.problem(withTyped: text) {
                problems.append("\(setting.label): \(problem)")
            } else if setting.leavesNoRemainder(text) {
                problems.append("\(setting.label): the values have to add up to less than 1.")
            }
        }
        return problems + likelihoodNamesMissing()
    }
}

extension PaupOptions {

    /// The value of a setting of the likelihood model: the word, the number or the text.
    func likelihood(_ key: String) -> String {
        return lsSettings[key] ?? PaupLikelihoodSetting.byKey[key]?.factory ?? ""
    }

    /// What was typed for a setting that takes a word or something typed.
    func likelihoodTyped(_ key: String) -> String {
        return lsSettings[key + PaupLikelihoodSetting.typed] ?? PaupLikelihoodSetting.byKey[key]?.factoryTyped ?? ""
    }

    /// Give a setting a value. A factory value is not kept.
    func setLikelihood(_ key: String, to value: String) {
        guard let setting = PaupLikelihoodSetting.byKey[key] else { return }
        lsSettings[key] = value == setting.factory ? nil : value
    }

    /// Keep what was typed for a setting that takes a word or something typed.
    func setLikelihoodTyped(_ key: String, to text: String) {
        guard let setting = PaupLikelihoodSetting.byKey[key] else { return }
        lsSettings[setting.typedKey] = text == setting.factoryTyped ? nil : text
    }

    /// Whether a setting is used, given the others.
    func likelihoodApplies(_ setting: PaupLikelihoodSetting) -> Bool {
        return setting.applies?(self) ?? true
    }

    /// Whether what is typed is waited for: the setting says it is typed, and nothing is.
    func likelihoodIsIncomplete(_ setting: PaupLikelihoodSetting) -> Bool {
        guard likelihoodApplies(setting), setting.kind == .choiceOrValue, likelihood(setting.key) == PaupLikelihoodSetting.typed else { return false }
        return likelihoodTyped(setting.key).trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Whether a setting is used and differs from the value PAUP* starts with.
    func likelihoodIsChanged(_ setting: PaupLikelihoodSetting) -> Bool {
        guard likelihoodApplies(setting), !likelihoodIsIncomplete(setting) else { return false }
        let value = likelihood(setting.key)
        if value != setting.factory { return true }
        if setting.kind == .choiceOrValue && value == PaupLikelihoodSetting.typed { return likelihoodTyped(setting.key) != setting.factoryTyped }
        return false
    }

    /// The value of a setting as PAUP* reads it.
    func likelihoodWritten(_ setting: PaupLikelihoodSetting) -> String {
        let value = likelihood(setting.key)
        let typed = likelihoodTyped(setting.key).trimmingCharacters(in: .whitespaces)
        switch setting.kind {
        case .choiceOrValue where value == PaupLikelihoodSetting.typed:
            return setting.isList || !setting.elements.isEmpty ? "(\(typed))" : typed
        case .choiceOrName where setting.named.contains(value) && !typed.isEmpty:
            return "\(value):\(typed)"
        default:
            // (a model partition that is taken away again: PAUP* knows no partition as none)
            if setting.key == "mpartition" && value.trimmingCharacters(in: .whitespaces).isEmpty { return "none" }
            // (rate classes of standard data that are taken away again: PAUP* starts with fullrev,
            // and takes that word to go back to it; found by running it)
            if setting.key == "genRclass" && value.trimmingCharacters(in: .whitespaces).isEmpty { return "fullrev" }
            return setting.isParenthesized ? "(\(value))" : value
        }
    }

    /// Whether a setting that is typed has nothing in it that PAUP* could read, and PAUP* has no
    /// word for nothing there: empty rate classes. It is then not told, as PAUP* would stop at it.
    func likelihoodIsBlank(_ setting: PaupLikelihoodSetting) -> Bool {
        guard setting.kind == .text, setting.key != "mpartition", setting.key != "genRclass" else { return false }
        return likelihood(setting.key).trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// The settings that need a name that has not been typed: site-specific rates from a
    /// character partition or a rate set. PAUP* stops at them.
    func likelihoodNamesMissing() -> [String] {
        guard criterion == Criteria.likelihood.rawValue else { return [] }
        return PaupLikelihoodSetting.all.filter { setting in
            likelihoodApplies(setting) && setting.kind == .choiceOrName && setting.named.contains(likelihood(setting.key))
                && likelihoodTyped(setting.key).trimmingCharacters(in: .whitespaces).isEmpty
        }.map { setting in
            let choice = setting.choices.first { $0.value == likelihood(setting.key) }?.title ?? likelihood(setting.key)
            return "\(setting.label): type the name of the \(choice.lowercased()), as it is defined in the data file."
        }
    }

    /// The settings that are told to PAUP*: those that differ from what it starts with.
    var likelihoodChanges: [PaupLikelihoodSetting] {
        return PaupLikelihoodSetting.all.filter { likelihoodIsChanged($0) }
    }

    /// The command that sets the likelihood model, or nothing if every setting has the value
    /// PAUP* starts with.
    ///
    /// `earlier` are the settings of the PAUP* Tools before this one in the session. PAUP* keeps
    /// the model from one tool to the next, so a setting one of them changed is told to PAUP*
    /// again, with the value it has here: the model PAUP* uses is the one this tool shows.
    func lsetString(after earlier: [PaupOptions] = []) -> String {
        let told = likelihoodTold(after: earlier)
        if told.isEmpty { return "" }
        return "lset " + told.map { "\($0.key)=\(likelihoodWritten($0))" }.joined(separator: " ") + ";"
    }

    /// Whether the tool names, as its model partition, the partition of a Partition tool.
    var usesSubsetsAsModelPartition: Bool {
        return criterion == Criteria.likelihood.rawValue
            && likelihood("mpartition").trimmingCharacters(in: .whitespaces).lowercased() == DataPartition.paupPartitionName
    }

    /// The commands that make a model partition of the subsets of a Partition tool, to go before
    /// the command that sets the likelihood model. PAUP* takes a model partition only of named
    /// models: each subset is given a model of its own name, with the settings of this tool (so
    /// that each subset has the same kind of model, and its own estimates), and the model
    /// partition (named as the character partition is) puts each model with its subset.
    /// - Parameter subsets: the names of the subsets, as they are written in the data file.
    func modelPartitionString(subsets: [String], after earlier: [PaupOptions] = []) -> String {
        guard usesSubsetsAsModelPartition, !subsets.isEmpty else { return "" }
        let own = likelihoodTold(after: earlier).filter { !["mpartition", "modelRates", "siteRates"].contains($0.key) }
        let settings = own.map { "\($0.key)=\(likelihoodWritten($0)) " }.joined()
        let models = subsets.map { "lset \(settings)modelName=\($0);" }
        return (models + ["modPartition \(DataPartition.paupPartitionName) = " + subsets.map { "\($0):\($0)" }.joined(separator: ", ") + ";"]).joined(separator: " ")
    }

    /// The settings that are told to PAUP* by a tool of a session: those that differ from what
    /// PAUP* starts with, here or in a tool before this one that set the likelihood model.
    func likelihoodTold(after earlier: [PaupOptions]) -> [PaupLikelihoodSetting] {
        let before = earlier.filter { $0.criterion == Criteria.likelihood.rawValue }
        return PaupLikelihoodSetting.all.filter { setting in
            guard likelihoodApplies(setting), !likelihoodIsIncomplete(setting), !likelihoodIsBlank(setting) else { return false }
            return likelihoodIsChanged(setting) || before.contains { $0.likelihoodIsChanged(setting) }
        }
    }

    /// Whether the tool has PAUP* estimate a parameter of the likelihood model, so that a tool
    /// after it in the session can take the estimate: it works by the likelihood criterion, on
    /// trees, with the setting at Estimate (or at Previous, which keeps an earlier estimate).
    func likelihoodEstimates(_ setting: PaupLikelihoodSetting) -> Bool {
        guard criterion == Criteria.likelihood.rawValue, likelihoodApplies(setting) else { return false }
        return ["estimate", PaupLikelihoodSetting.previous].contains(likelihood(setting.key))
    }

    /// Whether a setting can be given the value PAUP* estimated last: a tool before this one
    /// in the session estimates it.
    func likelihoodPreviousIsAvailable(_ setting: PaupLikelihoodSetting, after earlier: [PaupOptions]) -> Bool {
        return earlier.contains { $0.likelihoodEstimates(setting) }
    }

    /// The settings that ask for the value PAUP* estimated last, where there is none: no tool
    /// before this one in the session estimates them.
    func likelihoodPreviousWithoutEstimate(after earlier: [PaupOptions]) -> [PaupLikelihoodSetting] {
        guard criterion == Criteria.likelihood.rawValue else { return [] }
        return PaupLikelihoodSetting.all.filter { setting in
            likelihoodApplies(setting) && likelihood(setting.key) == PaupLikelihoodSetting.previous
                && !likelihoodPreviousIsAvailable(setting, after: earlier)
        }
    }

    func likelihoodSummary() -> [String] {
        let changes = likelihoodChanges
        if changes.isEmpty { return ["Every setting has its factory value"] }
        return changes.map { "\($0.key): \(likelihoodWritten($0))" }
    }
}

// MARK: - Tool tips

extension PaupLikelihoodSetting {

    /// What the setting is for, shown when the pointer rests on its row.
    var toolTip: String { return PaupLikelihoodSetting.toolTips[key] ?? "" }

    /// What each setting of the likelihood model is for, by keyword.
    static let toolTips: [String: String] = [
        // Substitution Model
        "NST": "The number of substitution types. With 1, all substitutions have the same rate (the Jukes-Cantor and F81 models). With 2, transitions and transversions have different rates (the K2P, HKY and F84 models). With 6, each pair of nucleotides has its own rate (the general time-reversible model).",
        "variant": "Which of the two models with 2 substitution types is used when the base frequencies are unequal: HKY (Hasegawa, Kishino and Yano) or F84 (Felsenstein). They differ in how the transition rate is made larger than the transversion rate.",
        "tratio": "The ratio of transitions to transversions. Choose Estimate to have PAUP* find the maximum likelihood estimate, Previous to use the last estimate made in the session, or Value to type the ratio.",
        "rmatrix": "The rates of the substitution types of the general time-reversible model: A-C, A-G, A-T, C-G and C-T. The rates are relative to the rate of G-T, which is 1. Choose Estimate to have PAUP* estimate them, Previous to use the last estimates made in the session, or Values to type them.",
        "rclass": "Which of the six rates are the same. Type six letters, one for each of A-C, A-G, A-T, C-G, C-T and G-T, in that order. Rates with the same letter are held equal. For example, abcdef gives every rate its own value, and abaaba gives one rate for transitions and one for transversions.",
        "baseFreq": "The frequencies of the nucleotides. Empirical uses the frequencies observed in the alignment. Equal sets each to 0.25. Estimate has PAUP* find the maximum likelihood estimates. Previous uses the last estimates made in the session. With Values, you type the frequencies of A, C and G, and the frequency of T is what is left.",
        "showQMatrix": "Print the matrix of instantaneous rates (the Q matrix) in the output of PAUP*.",
        // Rate Variation
        "rates": "How the rate of substitution varies from site to site. Equal gives every site the same rate. Gamma draws the rate of a site from a gamma distribution. Site specific gives each site the rate of the group it is assigned to.",
        "shape": "The shape parameter (alpha) of the gamma distribution of rates among sites. Small values mean that the rates of the sites differ greatly, and large values mean that they are nearly equal. Choose Estimate, Previous, or Value to type it.",
        "ncat": "The number of rate categories that stand for the gamma distribution. More categories follow the distribution more closely, and take more time.",
        "repRate": "Whether a rate category is given the mean or the median of the rates in that part of the gamma distribution.",
        "pinvar": "The proportion of sites that cannot change. Choose Estimate to have PAUP* estimate it, Previous to use the last estimate made in the session, or Value to type it. A value of 0 means that every site can change.",
        "siteRates": "Where the site-specific rates come from: a character partition, in which each subset has its own rate, or a rate set. Type the name of the partition or the rate set. A Partition Tool that is connected to the first PAUP* tool defines a partition named subsets.",
        "gRateScale": "A number that the rates of the gamma distribution are multiplied by. Choose Estimate, Previous, or Value to type it. The factory value is 1.",
        // Model Partition
        "mpartition": "The name of a model partition, in which each subset has its own model. With a Partition Tool connected to the first PAUP* tool, type subsets: each subset of that tool is then given a model with the settings of this page, and its own estimates of the parameters. Any other name has to be a model partition that is defined in the data file. Leave this empty to use one model for all of the characters.",
        "modelRates": "How the overall rates of the subsets of the model partition are related: None, Equal, estimated by PAUP* (Estimate), or the last estimates made in the session (Previous).",
        // Amino Acid Data
        "aaFreq": "The frequencies of the amino acids. Empirical uses the frequencies observed in the alignment. Equal sets them all equal. Estimate has PAUP* estimate them. Intrinsic uses the frequencies that belong to the rate matrix. With Values, you type them.",
        "aaRMatrix": "The matrix of rates of change between the amino acids. Choose one of the published matrices (JTT, PAM, MtREV, WAG, LG), One rate for the same rate between every pair, Estimate, Previous, or Values to type the rates.",
        // Standard Data
        "mkStateSpace": "How many states a character of standard (morphological) data can have under the Mk model. Variable gives each character the number of states observed for it. Fixed gives every character the same number of states.",
        "genFreq": "The frequencies of the states of standard data: those observed in the data (Empirical), all equal (Equal), estimated by PAUP* (Estimate), the last estimates (Previous), or typed (Values).",
        "genRmatrix": "The rates of change between the states of standard data. One rate uses the same rate between every pair of states. You can also have PAUP* estimate the rates, use the last estimates, or type them.",
        "genRclass": "Which of the rates between the states of standard data are the same. Type one letter for each rate. Rates with the same letter are held equal.",
        "condVar": "Whether the likelihood is calculated on the condition that every character is variable. Use Yes when the data hold only the characters that vary, as morphological data usually do. Automatic lets PAUP* decide from the data.",
        // Branch Lengths and Clock
        "clock": "Require the tree to follow a molecular clock: every tip is the same distance from the root. The tree is then rooted.",
        "paramClock": "How the tree of a molecular clock is described by its parameters when the likelihood is maximized: the method of Thorne, relative node ages, or the method of Rambaut. The choice affects the search for the maximum, not the model.",
        "userBrLens": "Use the branch lengths that came with the tree, and do not estimate them.",
        "initBrLen": "The branch lengths the optimization starts from: those of the method of Rogers and Swofford, the same with ACCTRAN parsimony lengths, least-squares lengths, or one value for every branch.",
        "startVals": "The values the parameters of the model start from when they are estimated: an approximation made by parsimony, or arbitrary values.",
        "mlDistforLS": "Use maximum likelihood distances when the initial branch lengths are found by least squares.",
        "lCollapse": "Collapse a branch whose length is effectively zero, so that the tree has a polytomy there.",
        "zeroLenTest": "Whether PAUP* tests if a branch has a length of zero, and how thoroughly: No, Crude (fast), or Full (slower and more exact).",
        // Optimization
        "optimizer": "The method used to maximize the likelihood over the parameters of the model: Praxis (which does not use derivatives) or L-BFGS (which does).",
        "blopt": "How the branch lengths are optimized: one at a time by the method of Newton, one at a time by the method of Brent, or all at once.",
        "maxPass": "The largest number of passes over the tree that are made when the branch lengths are optimized.",
        "spToler": "How small the change in the likelihood has to be for the optimization to stop, when the calculations are in single precision.",
        "dpToler": "How small the change in the likelihood has to be for the optimization to stop, when the calculations are in double precision.",
        "approxLim": "During a search, a rearrangement is first scored approximately. It is scored in full only when the approximate score is within this percentage of the best score. None scores every rearrangement in full.",
        "adjustAppLim": "Let PAUP* change the approximation limit during a search, according to how well the approximate scores predict the full ones.",
        "fastStep": "Use a faster, approximate calculation of the likelihood when taxa are added to the tree by stepwise addition.",
        "logIter": "Print the progress of each iteration of the optimization in the output of PAUP*.",
        // Ancestral States and Output
        "recon": "How ancestral states are reconstructed. Marginal finds the most probable state at each node by itself. Joint finds the set of states, over all of the nodes, that is most probable.",
        "allProbs": "Print the probability of every state at each node, not only the most probable state.",
        "scoreDigits": "The number of digits after the decimal point when the likelihood score is printed. Automatic lets PAUP* choose.",
        // Computation
        "precision": "Whether the likelihood is calculated in single or double precision. Single is faster and uses less memory. Double is more exact.",
        "vectorize": "Use the vector instructions of the processor to make the likelihood calculations faster.",
        "nthreads": "The number of threads used for the likelihood calculations. Automatic lets PAUP* choose from the number of processor cores.",
        "clRescale": "The conditional likelihoods are rescaled when they become smaller than this number, so that they do not become too small to be held as numbers on large trees.",
        "useBeagle": "Whether the BEAGLE library is used for the likelihood calculations, and on which resource: the processor (CPU), a graphics processor (GPU), or a resource you give by its number. BEAGLE has to be installed.",
        "invarSiteMem": "How the calculations for invariable sites are held in memory when BEAGLE is used: Compact uses less memory, and Full store uses more.",
    ]
}

extension PaupOptions {

    /// What each setting of the distance and the parsimony criterion is for, by the name the
    /// options hold it under.
    static let criterionToolTips: [String: String] = [
        "dsDistance": "How the distance between two sequences is calculated. Total, mean and absolute count differences. The p-distance is the proportion of sites that differ. The others correct for more than one substitution at a site, under the model named (JC, F81, Tajima-Nei, Kimura, F84, HKY85, Tamura-Nei, general time-reversible, LogDet).",
        "dsRates": "Whether the rate of substitution is taken to be the same at every site (equal), or to follow a gamma distribution, when the distances are corrected.",
        "dsShape": "The shape parameter (alpha) of the gamma distribution of rates among sites. Small values mean that the rates of the sites differ greatly.",
        "dsPinvar": "The proportion of sites taken to be unable to change. Those sites are left out when the distances are calculated. Enter none, or a number between 0 and 1.",
        "dsRemoveFreq": "When a proportion of invariable sites is removed, which nucleotides the removed sites are taken to hold: in proportion to the base frequencies, or equally of each nucleotide.",
        "dsEstFreq": "Which sites the base frequencies are estimated from when invariable sites are removed: all of the sites, or the constant sites only.",
        "dsAllSitesMean": "For the mean distance, whether the number of differences is divided by the number of all sites, or only by the number of sites at which both sequences have a nucleotide.",
        "dsObjective": "How a tree is judged by the distances. Minimum evolution prefers the tree with the smallest sum of branch lengths. Least squares prefers the tree whose path lengths fit the distances best: unweighted, or with each distance weighted by the inverse of the distance or of its square.",
        "dsSubst": "Which substitutions are counted in the distance: all of them, transversions only (TV), transitions only (TI), or the ratio of transitions to transversions (TRatio).",
        "dsMissDist": "What is done with a distance that cannot be calculated, because two sequences are too different or share too few sites. Infer estimates it from the other distances. Ignore leaves that pair out.",
        "dsNegBrLen": "What is done with a branch whose estimated length is negative: prohibit negative lengths, allow them, set them to zero, or set them to their absolute value.",
        "dsDCollapse": "Collapse a branch whose length is zero, so that the tree has a polytomy there.",
        "psStepMatrix": "Whether the changes between character states have different costs. With no, every change costs one step. With yes, the cost of each change is taken from the step matrix you enter. A step matrix is used with DNA or RNA data only.",
        "psOpt": "How the changes are placed on the tree when more than one placing takes the same number of steps. The branch lengths of the trees depend on it; the trees that are found and their scores do not. With accTran, a change is placed as near the base of the tree as it can be. With delTran, it is placed as near the tips as it can be. With minF, the changes are placed so that the f-value is smallest.",
        "psStepMatrixVal": "The step matrix: the cost of a change from the base of the row to the base of the column. A cost is a number that is 0 or more.",
    ]

    /// What each setting of a search is for, by the name the options hold it under.
    static let searchToolTips: [String: String] = [
        // heuristic search
        "hsSwap": "How the trees are rearranged to look for better ones. NNI (nearest-neighbor interchange) tries the fewest rearrangements and is fastest. SPR (subtree pruning and regrafting) tries more. TBR (tree bisection and reconnection) tries the most and is slowest. With none, the trees are not rearranged.",
        "hsKeep": "Keep every tree whose score is no worse than this number, not only the best trees. Enter no to keep only the best trees.",
        "hsMulTrees": "Whether all of the best trees found are saved (yes), or only one of them (no). With yes, each saved tree is rearranged in turn.",
        "hsReconLimit": "The largest reconnection distance that is tried when a subtree is put back on the tree. A small number tries only reconnections near where the subtree was, and is faster. Enter infinity to try every reconnection.",
        "hsNBest": "The number of best trees that are kept. Enter all to keep every tree that the other settings allow.",
        "hsRetain": "Whether the trees that are in memory when the search starts are kept, with the trees the search finds.",
        "hsAllSwap": "Whether every one of the best trees is rearranged, also when a better tree has been found. With no, the search goes on from the better tree at once.",
        "hsUseNonMin": "Whether trees that are not the best, but are kept because of the Keep setting, are rearranged too.",
        "hsSteepest": "Whether the search follows the steepest descent: all of the rearrangements of a tree are tried, and the search goes on from the best of them. With no, it goes on from the first better tree found.",
        "hsRearrLimit": "The largest number of rearrangements tried in the search. Enter none for no limit.",
        "hsAbortRep": "Whether a replicate is ended when the limit on the number of rearrangements is reached, and the next replicate is started.",
        "hsNChuck": "The largest number of trees, with a score no better than the Chuck score, that are kept in a replicate. It keeps a replicate from filling memory with trees of a poor score. Enter 0 for no limit.",
        "hsChuckScore": "The score used with the number of trees to chuck: no more than that number of trees with this score or worse are kept in a replicate. Enter no for none.",
        "hsNreps": "The number of replicates of the search. Each replicate starts from another tree, made by adding the taxa in a random order.",
        "hsRandomize": "What is random in each replicate: the order in which the taxa are added to make the starting tree (addSeq), or the starting tree itself (trees).",
        "hsAddSeq": "The order in which the taxa are added to make the starting tree. Simple and closest choose the next taxon by its distance from those in the tree. AsIs uses the order of the data. Random uses a random order, and is needed for more than one replicate. Furthest adds the most distant taxa first.",
        "hsHold": "The number of trees held at each step when the taxa are added to make the starting tree. With more than 1, several partial trees are followed.",
        // branch and bound
        "bbKeep": "Keep every tree whose score is no worse than this number, not only the best trees. Enter no to keep only the best trees.",
        "bbMulTrees": "Whether all of the best trees are saved (yes), or only one of them (no).",
        "bbUpBound": "A score that the best tree is known not to be worse than. A tree that is already worse than this bound is not followed further. A good bound makes the search faster. With 0, PAUP* finds a bound itself.",
        "bbAddSeq": "The order in which the taxa are added in the branch-and-bound search. The order does not change the result, but it can change how long the search takes.",
        // exhaustive search
        "exKeep": "Keep every tree whose score is no worse than this number, not only the best trees. Enter no to keep only the best trees.",
    ]

    /// Give the controls of a page that show a setting of the distance or the parsimony
    /// criterion, or of a search, their tool tips, and the labels next to them.
    static func addCriterionToolTips(in view: NSView) {
        if let control = view as? NSControl {
            for binding in [NSBindingName.selectedIndex, .value, .selectedValue, .selectedTag] {
                guard let path = control.infoForBinding(binding)?[.observedKeyPath] as? String,
                      let name = path.components(separatedBy: ".").last, let tip = criterionToolTips[name] ?? searchToolTips[name] else { continue }
                control.toolTip = tip
                // (the label of the setting is beside its control)
                for sibling in control.superview?.subviews ?? [] where sibling !== control {
                    if let label = sibling as? NSTextField, !label.isEditable, label.toolTip == nil { label.toolTip = tip }
                }
                break
            }
        }
        for sub in view.subviews { addCriterionToolTips(in: sub) }
    }
}
