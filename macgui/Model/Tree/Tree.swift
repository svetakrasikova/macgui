import Cocoa


class Tree: NSObject, NSCoding {
    
    var root: Node
    var tSequence : [Node] {
        return root.passDown()
    }
    
    enum TreeError: Error {
        
        case badNewickString
        case unaryBranch
    }
    
    var numberOfTaxa: Int {
        (self.tSequence.filter { $0.isLeaf }).count
    }
    
    var nodeCoordinates: [NSPoint] = []
    
    
    enum Key: String {
        case root, nodeCoordinates, annotatedNewick
    }

    /// The tree as RevBayes wrote it, if it wrote values on the nodes besides
    /// their numbers (the rates of the branches, say, as mnExtNewick does):
    /// in Newick format with those values as comments. The tree itself holds
    /// only names and lengths; this is what RevBayes is given to sum up.
    var annotatedNewick: String?

    /// How much the tree counts when trees are summed up: 1, unless it is one of several trees
    /// that stand for one result (the equally parsimonious trees of one search share a weight of 1).
    var weight: Double = 1
    
    
    func encode(with coder: NSCoder) {
        coder.encode(root, forKey: Key.root.rawValue)
        coder.encode(nodeCoordinates, forKey: Key.nodeCoordinates.rawValue)
        coder.encode(annotatedNewick, forKey: Key.annotatedNewick.rawValue)
        coder.encode(weight, forKey: "weight")
    }
    
    required init?(coder: NSCoder) {
        root = coder.decodeObject(forKey: Key.root.rawValue) as! Node
        nodeCoordinates = coder.decodeObject(forKey: Key.nodeCoordinates.rawValue) as? [NSPoint] ?? []
        annotatedNewick = coder.decodeObject(forKey: Key.annotatedNewick.rawValue) as? String
        if coder.containsValue(forKey: "weight") { weight = coder.decodeDouble(forKey: "weight") }     // (a document from before has none)
    }
    
    init(root: Node) {
        self.root = root
    }
    
    
    //    MARK: - Coordinates
    
    /// Whether the nodes have been given their places since the tree was
    /// created or read from a file. Not saved: a tree is laid out again when
    /// it is first drawn after a document is opened.
    private var isLaidOut: Bool = false
    
    /// Whether the tree is drawn with its branches as long as their lengths
    /// say, if it has lengths; otherwise every tip is drawn at the same height.
    /// Not saved: it is how a viewer wants the tree drawn.
    var drawsBranchLengths: Bool = false {
        didSet { if drawsBranchLengths != oldValue { isLaidOut = false } }
    }

    /// Whether the nodes of the tree have ages with intervals (see NodeAges), which are drawn as
    /// bars along a scale of time when the tree is drawn by the lengths of its branches.
    var hasNodeAges: Bool = false
    /// The share of the sampled ages the intervals hold.
    var nodeAgeLevel: Double = 0.95

    /// Whether any branch of the tree has a length.
    var hasBranchLengths: Bool {
        return tSequence.contains { $0.ancestor != nil && $0.branchLength > 0 }
    }

    /// The greatest distance from the root to a tip, along the branches, as
    /// the tree was last laid out; zero if it was not laid out by its lengths.
    private(set) var drawnHeight: Double = 0

    /// Give the nodes their places for drawing, unless that has been done.
    func layOutIfNeeded() {
        if !isLaidOut {
            setCoordinates()
        }
    }
    
    func setCoordinates() {
        
        let tSequence = self.tSequence
        guard !tSequence.isEmpty else { return }
        isLaidOut = true
        nodeCoordinates = []
        
        for node in tSequence {
            if node.isLeaf {
                node.depthFromTip = 0
            } else {
                let maxDepth = (node.descendants.map {($0.depthFromTip)}).max()
                node.depthFromTip = (maxDepth ?? 0) + 1
            }
            
        }
        
        let depthOfRoot = max(root.depthFromTip, 1)
        
        
        for node in tSequence {
            node.point.y = 1.0 - (CGFloat(node.depthFromTip)/CGFloat(depthOfRoot))
        }

        // by the lengths of the branches: each node as far from the root as its branches add up to
        drawnHeight = 0
        if drawsBranchLengths && hasBranchLengths {
            var height: [ObjectIdentifier: Double] = [ObjectIdentifier(root): 0]
            for node in tSequence.reversed() where node !== root {      // ancestors before descendants
                let above = node.ancestor.flatMap { height[ObjectIdentifier($0)] } ?? 0
                height[ObjectIdentifier(node)] = above + max(node.branchLength, 0)
            }
            let tallest = height.values.max() ?? 0
            if tallest > 0 {
                drawnHeight = tallest
                for node in tSequence {
                    node.point.y = CGFloat((height[ObjectIdentifier(node)] ?? 0) / tallest)
                }
            }
        }
        
        var x: CGFloat = 0.0
        var maximumX: CGFloat = 0.0
        var maximumY: CGFloat = 0.0
        
        for node in tSequence {
            
            if node.isLeaf {
                node.point.x = x
                x += 1.0
                let depth = CGFloat(node.getDepth())
                if depth > maximumY { maximumY = depth }
                
            } else {
                
                // midway between the leftmost and the rightmost descendant
                let xs = node.descendants.map { $0.point.x }
                let xMin: CGFloat = xs.min() ?? 0.0
                let xMax: CGFloat = xs.max() ?? 0.0
                
                node.point.x = xMin + (xMax - xMin)*0.5
            }
            
            if node.x  > maximumX {
                maximumX = node.x
            }
        }
        
        for node in tSequence {
            node.point.x = maximumX > 0 ? node.point.x/maximumX : 0.5
            let point: NSPoint = NSPoint(x: node.point.x, y: node.point.y)
            self.nodeCoordinates.append(point)
        }
        
    }
    
    //    MARK: - Tree from Newick String
    
    init(newickString: String) throws {
        
        do {
            let newick = try NewickString(nStr: newickString)
            self.root = Tree.treeFromNewick(newickTokens: newick.newickTokens)
            
        } catch {
            throw TreeError.badNewickString
        }
        
        super.init()
    }
    
    class func treeFromNewick(newickTokens: [String]) -> Node {
        var firstNode = true
        var root = Node()
        var p : Node? = nil
        var readingBrlen : Bool = false
        var idx : Int = 0
        for token in newickTokens {
            if token == "(" {
                if firstNode {
                    p = Node()
                    p?.index = idx
                    idx += 1
                    root = p!
                    firstNode = false
                } else {
                    let q = Node()
                    q.index = idx
                    idx += 1
                    q.ancestor = p
                    p?.descendants.append(q)
                    p = q
                }
                readingBrlen = false
            } else if token == ")" {
                p = p?.ancestor
                readingBrlen = false
            } else if token == "," {
                p = p?.ancestor
                readingBrlen = false
            } else if token == ":" {
                readingBrlen = true
            } else if token == ";" {
                
            } else {
                if readingBrlen == false {
                    let q = Node()
                    q.index = idx
                    idx += 1
                    q.name = String(token)
                    q.ancestor = p
                    p?.descendants.append(q)
                    p = q
                } else {
                    p?.branchLength = Double(token)!
                    readingBrlen = false
                }
            }
        }
        return root
    }
    
    
//    MARK: - Printing Tree
    
    override var description: String {
        
        let nodes = tSequence
        var str: String = ""
        str += "Tree\n"
        str += "   Number of nodes = \(nodes.count)\n"
        str += "   Root = \(String(describing: root.index))\n"
        str += "   Postorder = ( "
        for n in tSequence {
            str += "\(String(describing: n.index)) "
        }
        str += ")\n"
        for n in nodes {
            print(n)
        }
        return str
    }
    
    func showTree() {
        root.show(node: root, indent: 0)
    }
    
//    MARK: - Rooting Tree
    
/**
      Creates a copy of the tree  with the birfurcating (binary) root, using the outgroup method.
     - Parameter taxon: The name of the leaf node to serve as the outgroup
     - Returns: A tree identical to the input tree with the possible exception of the root node that is obligatorily binary branching.
     - Remark: If the input tree is binary at the root, its copy is returned.
     
     */
    
    func rootWithOutgroup(_ taxon: String) throws -> Tree {
        
        guard self.root.descendants.count > 2 else { return self }
        
        let outgroup = Node()
        outgroup.name = taxon
        let newRoot = Node()
        newRoot.descendants = [outgroup]
        
        if let ingroup = try! root.removeLeafWith(taxonName: taxon) {
            newRoot.descendants.append(contentsOf: ingroup.passDown())
        }
        
        return Tree(root: newRoot)
    }
    
    class func numBranches(numLeaves: Int, rooted: Bool) -> Int {
        return rooted ? 2*numLeaves-2 : 2*numLeaves-3
    }
    
}
