//
//  RevBayesCatalogTests.swift
//  macguiTests
//
//  Checks that the Model Tool's types, distributions and functions are read
//  from the RevBayes core, and that they are matched to variables correctly.
//

import XCTest
@testable import macgui

class RevBayesCatalogTests: XCTestCase {

    let catalog = RevBayesCatalog.shared

    func variable(_ type: String, _ dimension: Int = 0) -> PaletteVariable? {
        return catalog.variables.first { $0.type == type && $0.dimension == dimension }
    }

    func distributions(for variable: PaletteVariable) -> [String] {
        return catalog.distributions.filter { $0.canDefine(variable) }.map { $0.revName }
    }

    func functions(for variable: PaletteVariable) -> [String] {
        return catalog.functions.filter { $0.canDefine(variable) }.map { $0.revName }
    }

    func testCatalogComesFromCore() {
        XCTAssertTrue(catalog.isFromCore)
        XCTAssertGreaterThan(catalog.variables.count, 50)
        XCTAssertGreaterThan(catalog.distributions.count, 100)
        XCTAssertGreaterThan(catalog.functions.count, 100)
    }

    func testTypeHierarchy() {
        XCTAssertEqual(catalog.superclasses(of: "Probability"), ["RealPos", "Real"])
        XCTAssertTrue(catalog.isType("RateMatrix", kindOf: "RateGenerator"))
        XCTAssertTrue(catalog.isType("TimeTree", kindOf: "Tree"))
        XCTAssertFalse(catalog.isType("Real", kindOf: "RealPos"))
    }

    func testExponentialDistribution() throws {
        let exponential = try XCTUnwrap(catalog.distributions.first { $0.revName == "dnExponential" && $0.domain == "RealPos" })
        XCTAssertEqual(exponential.domainDimension, 0)
        XCTAssertFalse(exponential.descriptiveString.isEmpty)
        let lambda = try XCTUnwrap(exponential.parameters.first)
        XCTAssertEqual(lambda.name, "lambda")
        XCTAssertEqual(lambda.type, "RealPos")
        XCTAssertEqual(lambda.dimension, 0)
    }

    func testDistributionsForPositiveReal() throws {
        let scalar = distributions(for: try XCTUnwrap(variable("RealPos")))
        XCTAssertTrue(scalar.contains("dnExponential"))
        XCTAssertTrue(scalar.contains("dnGamma"))
        XCTAssertTrue(scalar.contains("dnBeta"), "a distribution on a subtype (Probability) can define a RealPos")
        XCTAssertFalse(scalar.contains("dnDirichlet"))
        XCTAssertFalse(scalar.contains("dnPoisson"))

        let vector = distributions(for: try XCTUnwrap(variable("RealPos", 1)))
        XCTAssertFalse(vector.contains("dnExponential"), "a scalar distribution does not define a vector")
    }

    func testDistributionsForTreesAndData() throws {
        XCTAssertTrue(distributions(for: try XCTUnwrap(variable("BranchLengthTree"))).contains("dnUniformTopology"))
        XCTAssertTrue(distributions(for: try XCTUnwrap(variable("Tree"))).contains("dnUniformTopology"))
        XCTAssertTrue(distributions(for: try XCTUnwrap(variable("Simplex"))).contains("dnDirichlet"))
        XCTAssertTrue(distributions(for: try XCTUnwrap(variable("AbstractHomologousDiscreteCharacterData"))).contains("dnPhyloCTMC"))
    }

    func testRateMatrixFunctions() throws {
        let names = functions(for: try XCTUnwrap(variable("RateMatrix")))
        for name in ["fnJC", "fnHKY", "fnGTR"] {
            XCTAssertTrue(names.contains(name), "\(name) is missing")
        }
        XCTAssertFalse(names.contains("fnTreeAssembly"))
        XCTAssertFalse(catalog.functions.contains { $0.revName == "readTrees" }, "procedures are not model functions")
        XCTAssertFalse(catalog.functions.contains { $0.revName == "dnorm" || $0.revName == "rnorm" })
    }

    func testParameterMatching() throws {
        let ctmc = try XCTUnwrap(catalog.distributions.first { $0.revName == "dnPhyloCTMC" })
        let tree = try XCTUnwrap(ctmc.parameters.first { $0.name == "tree" })
        XCTAssertFalse(tree.isOptional)
        XCTAssertTrue(tree.accepts(type: "TimeTree", superclasses: catalog.superclasses(of: "TimeTree"), dimension: 0))
        XCTAssertFalse(tree.accepts(type: "Real", superclasses: [], dimension: 0))

        let q = try XCTUnwrap(ctmc.parameters.first { $0.name == "Q" })
        let rateMatrixSuperclasses = catalog.superclasses(of: "RateMatrix")
        XCTAssertTrue(q.accepts(type: "RateMatrix", superclasses: rateMatrixSuperclasses, dimension: 0))
        XCTAssertTrue(q.accepts(type: "RateMatrix", superclasses: rateMatrixSuperclasses, dimension: 1), "branch-specific rate matrices")
        XCTAssertFalse(q.accepts(type: "RateMatrix", superclasses: rateMatrixSuperclasses, dimension: 2))

        let rootFrequencies = try XCTUnwrap(ctmc.parameters.first { $0.name == "rootFrequencies" })
        XCTAssertTrue(rootFrequencies.isOptional)
    }

    func testNamesAreUniqueForAVariable() {
        for variable in catalog.variables {
            for list in [catalog.distributions, catalog.functions] {
                let names = list.filter { $0.canDefine(variable) }.map { $0.name }
                XCTAssertEqual(names.count, Set(names).count, "ambiguous names for \(variable.type) dimension \(variable.dimension)")
            }
        }
    }

    func testNodeCheckerIgnoresOptionalParameters() throws {
        let normal = try XCTUnwrap(catalog.distributions.first { $0.revName == "dnNormal" && $0.parameters.count == 2 })
        XCTAssertTrue(normal.parameters.allSatisfy { $0.isOptional })
        let gamma = try XCTUnwrap(catalog.distributions.first { $0.revName == "dnGamma" })
        XCTAssertEqual(gamma.parameters.filter { !$0.isOptional }.count, 2)
    }

    func testDistributionSurvivesArchiving() throws {
        let ctmc = try XCTUnwrap(catalog.distributions.first { $0.revName == "dnPhyloCTMC" })
        let data = try NSKeyedArchiver.archivedData(withRootObject: ctmc, requiringSecureCoding: false)
        let copy = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: data) as? Distribution)
        XCTAssertEqual(copy.revName, "dnPhyloCTMC")
        XCTAssertEqual(copy.domainDimension, 0)
        XCTAssertEqual(copy.parameters.count, ctmc.parameters.count)
        let q = try XCTUnwrap(copy.parameters.first { $0.name == "Q" })
        XCTAssertEqual(q.acceptedTypes, ["RateGenerator", "RateGenerator[]", "SiteMixtureModel"])
    }

    /// The storyboard lays out five parameter rows; distributions with more
    /// parameters get additional rows.
    func testVariableControllerShowsAllParameters() throws {

        class Controller: ModelStochasticVariableController {
            var list: [Distribution] = []
            override var distributions: [Distribution] { return list }
        }

        let storyboard = NSStoryboard(name: "VariableController", bundle: Bundle(for: ModelStochasticVariableController.self))
        let ctmc = try XCTUnwrap(RevBayesCatalog.shared.distributions.first { $0.revName == "dnPhyloCTMC" })
        XCTAssertGreaterThan(ctmc.parameters.count, 5)

        let controller = try XCTUnwrap(storyboard.instantiateController(identifier: "VariableController") { coder in
            Controller(coder: coder)
        } as? Controller)
        controller.list = [ctmc]
        _ = controller.view
        controller.setDistributionParameters(distributionName: ctmc.name)

        let rows = controller.parametersStack
        XCTAssertGreaterThanOrEqual(rows.count, ctmc.parameters.count)
        for (index, parameter) in ctmc.parameters.enumerated() {
            let row = rows[index]
            XCTAssertFalse(row.isHidden)
            let label = try XCTUnwrap(row.subviews.compactMap { $0 as? NSTextField }.first)
            XCTAssertEqual(label.stringValue, parameter.name)
            XCTAssertNotNil(row.subviews.compactMap { $0 as? NSPopUpButton }.first)
        }

        // a distribution with fewer parameters hides the rows it does not use
        let gamma = try XCTUnwrap(RevBayesCatalog.shared.distributions.first { $0.revName == "dnGamma" })
        controller.list = [gamma]
        controller.setDistributionParameters(distributionName: gamma.name)
        XCTAssertEqual(controller.parametersStack.filter { !$0.isHidden }.count, gamma.parameters.count)
    }

    /// The Model Tool window opens with the palette showing the variable types.
    func testModelToolWindowShowsPalette() throws {

        let windowController = try XCTUnwrap(NSStoryboard.loadWC(StoryBoardName.modelTool) as? ModelToolWindowController)
        windowController.parameters = PaletteCategory.paletteCategoryList(palettItemsList: RevBayesCatalog.shared.variables)
        windowController.showWindow(nil)
        defer { windowController.close() }

        let splitViewController = try XCTUnwrap(windowController.contentViewController as? ModelToolViewController)
        splitViewController.parameters = windowController.parameters
        let palette = try XCTUnwrap(splitViewController.paletteViewController)
        palette.delegate = splitViewController

        XCTAssertFalse(try XCTUnwrap(windowController.leftSidebarItem).isCollapsed)
        // two categories (Variables, Plates) plus every variable type and the plate
        XCTAssertEqual(palette.outlineView.numberOfRows, 2 + RevBayesCatalog.shared.variables.count + 1)
    }

    /// Every toolbar button of the Model Tool window is wired to an action that exists.
    func testModelToolToolbarActionsExist() throws {

        let windowController = try XCTUnwrap(NSStoryboard.loadWC(StoryBoardName.modelTool) as? ModelToolWindowController)
        let toolbar = try XCTUnwrap(windowController.window?.toolbar)
        var actions: [String] = []
        for item in toolbar.items {
            guard let control = item.view as? NSControl, let action = control.action, let target = control.target as? NSObject else { continue }
            XCTAssertTrue(target.responds(to: action), "\(type(of: target)) does not implement \(action)")
            actions.append(NSStringFromSelector(action))
        }
        XCTAssertTrue(actions.contains("collapseLeftSidebar:"), "the palette button is not wired up: \(actions)")
    }
}
