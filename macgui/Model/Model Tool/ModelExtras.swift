//
//  ModelExtras.swift
//  macgui
//
//  Parts of a model that a Rev script can say and the graph could not hold
//  before: a value written as Rev text (a distribution given to another
//  distribution), the methods of a variable (tree.treeLength()), and the moves
//  a script proposes for a variable.
//

import Foundation

/// A value of a parameter that is kept as the Rev text that makes it, such as
/// `dnExponential(10.0)` for a parameter that takes a distribution.
@objc(RevLiteral)
class RevLiteral: NSObject, NSCoding {

    let text: String

    init(text: String) {
        self.text = text
    }

    func encode(with coder: NSCoder) {
        coder.encode(text, forKey: "text")
    }

    required init?(coder: NSCoder) {
        text = coder.decodeObject(forKey: "text") as? String ?? ""
    }

    override func isEqual(_ object: Any?) -> Bool {
        return (object as? RevLiteral)?.text == text
    }

    override var hash: Int {
        return text.hashValue
    }
}

/// A move for a variable: its Rev name, how often it is tried, and any other
/// arguments it is given, as Rev text ("tune=TRUE, tuneModelPrior=TRUE").
typealias MoveChoice = (revName: String, weight: Double, options: String)

extension RevBayesCatalog {

    /// The methods of variables that can be shown in a model graph, written
    /// as functions whose first parameter is the variable the method is of.
    /// A method `x.treeLength()` is the function `.treeLength` of `x`.
    ///
    /// RevBayes does not list the methods of its types, so those that models
    /// use are listed here.
    static let methods: [Distribution] = {
        // (name, type the method is of, type it gives, dimension it gives, what it is)
        let list: [(String, String, String, Int, String)] = [
            ("treeLength", "Tree", "RealPos", 0, "The sum of the lengths of the branches of a tree."),
            ("rootAge", "TimeTree", "RealPos", 0, "The age of the root of a tree."),
            ("ntips", "Tree", "Natural", 0, "The number of tips of a tree."),
            ("isReversible", "RateGenerator", "Bool", 0, "Whether a rate matrix that is drawn from the time-reversible and non-reversible models is time reversible now."),
            ("getPi", "RateGenerator", "Simplex", 0, "The stationary frequencies of a rate matrix drawn from dnNucleotideRateMatrixMixture."),
            ("getRates", "RateGenerator", "RealPos", 1, "The rates of a rate matrix drawn from dnNucleotideRateMatrixMixture."),
            ("getU", "RateGenerator", "Probability", 1, "The point in the polyhedron of a rate matrix drawn from dnNucleotideRateMatrixMixture."),
            ("lnPriorOdds", "RateGenerator", "Real", 0, "The log of the prior odds of the time-reversible over the non-reversible model."),
            ("lnRhoReversible", "RateGenerator", "Real", 0, "The log of the prior probability of the time-reversible model."),
            ("lnRhoNonReversible", "RateGenerator", "Real", 0, "The log of the prior probability of the non-reversible model."),
        ]
        let entries: [[String: Any]] = list.map { name, of, gives, dimension, description in
            ["name": "." + name, "revName": "." + name, "domain": gives, "domainDimension": dimension, "descriptiveString": description,
             "parameters": [["name": "of", "type": of, "dimension": 0, "descriptiveString": "The variable the method is of."]]]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: entries),
              let methods = try? JSONDecoder().decode([Distribution].self, from: data) else { return [] }
        return methods
    }()
}

extension Distribution {

    /// The name of the method, if this stands for a method of a variable
    /// (see `RevBayesCatalog.methods`) and not a function called by name.
    var methodName: String? {
        return revName.hasPrefix(".") ? String(revName.dropFirst()) : nil
    }
}
