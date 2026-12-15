//
//  CoreIntrospection.hpp
//  macgui
//
//  Queries the RevBayes workspace for the variable types, distributions and
//  functions that the Model Tool offers, and describes them as JSON.
//
//  Plain C++ (no Cocoa), so that it can also be exercised outside the app.
//  Header-only: include it from exactly one translation unit per binary.
//

#ifndef CoreIntrospection_hpp
#define CoreIntrospection_hpp

#include <cctype>
#include <map>
#include <set>
#include <string>
#include <vector>

#include "ArgumentRule.h"
#include "ArgumentRules.h"
#include "ConstructorFunction.h"
#include "Procedure.h"
#include "FunctionTable.h"
#include <memory>

// The function table of RevBayes holds its functions as plain pointers in version 1.4.2 and as
// std::unique_ptr in later versions. functionOf gives the plain pointer for either, so that this
// code can be compiled with both.
inline RevLanguage::Function* functionOf(RevLanguage::Function* f) { return f; }
inline RevLanguage::Function* functionOf(const std::unique_ptr<RevLanguage::Function>& f) { return f.get(); }
#include "MethodTable.h"
#include "RbHelpEntry.h"
#include "RbHelpSystem.h"
#include "RevObject.h"
#include "RlDistribution.h"
#include "RlFunction.h"
#include "RlMonitor.h"
#include "RlMove.h"
#include "TypeSpec.h"
#include "Workspace.h"
#include "nlohmann-json.h"

namespace CoreIntrospection {

    using json = nlohmann::json;

    /** Split a Rev type such as "RealPos[][]" into its element type and dimension. */
    inline void splitType(const std::string& revType, std::string& base, int& dimension) {

        base = revType;
        dimension = 0;
        while (base.size() >= 2 && base.compare(base.size() - 2, 2, "[]") == 0)
            {
            base.erase(base.size() - 2);
            dimension++;
            }
    }

    /** The names of the types that the type derives from, nearest first. */
    inline std::vector<std::string> superclasses(const RevLanguage::TypeSpec& typeSpec) {

        std::vector<std::string> names;
        for (const RevLanguage::TypeSpec* p = typeSpec.getParentTypeSpec(); p != NULL; p = p->getParentTypeSpec())
            {
            if (p->getType() != "RevObject" && p->getType() != "ModelObject")
                names.push_back(p->getType());
            }
        return names;
    }

    /** One-paragraph description from the RevBayes help system, or "" if there is none. */
    inline std::string helpDescription(const std::string& revName) {

        try
            {
            RevBayesCore::RbHelpSystem& help = RevBayesCore::RbHelpSystem::getHelpSystem();
            if (help.isHelpAvailableForQuery(revName) == true)
                {
                const RevBayesCore::RbHelpEntry& entry = help.getHelp(revName);
                if (entry.getDescription().empty() == false)
                    return entry.getDescription();
                return entry.getTitle();
                }
            }
        catch (...)
            {
            }
        return "";
    }

    /** Describe the arguments of a distribution or function. */
    inline json describeParameters(const RevLanguage::ArgumentRules& rules) {

        json parameters = json::array();
        for (size_t i = 0; i < rules.size(); i++)
            {
            const RevLanguage::ArgumentRule& rule = rules[i];
            // "..." stands for any number of further values (v(a, b, c), simplex(a, b, c))
            const bool ellipsis = rule.isEllipsis();

            // An argument may accept several types. The first is the primary
            // one; all of them are listed in "acceptedTypes".
            const std::vector<RevLanguage::TypeSpec>& typeSpecs = rule.getArgumentTypeSpec();
            json accepted = json::array();
            std::string type = "";
            int dimension = 0;
            for (size_t t = 0; t < typeSpecs.size(); t++)
                {
                std::string base;
                int dim;
                splitType(typeSpecs[t].getType(), base, dim);
                if (t == 0)
                    {
                    type = base;
                    dimension = dim;
                    }
                json a;
                a["type"] = base;
                a["dimension"] = dim;
                accepted.push_back(a);
                }

            json p;
            p["name"] = (ellipsis == true ? std::string("...") : rule.getArgumentLabel());
            p["isEllipsis"] = ellipsis;
            // the other names the argument can be given by (origin or rootAge, psi or phi)
            p["aliases"] = rule.getArgumentAliases();
            p["type"] = type;
            p["dimension"] = dimension;
            p["descriptiveString"] = rule.getArgumentDescription();
            p["isOptional"] = (ellipsis == true ? true : rule.hasDefault());
            p["acceptedTypes"] = accepted;
            parameters.push_back(p);
            }
        return parameters;
    }

    /**
     * Collects the variable types that the Model Tool can offer: every type is
     * recorded with the dimensions in which it occurs and the type spec of its
     * element type (from which the superclasses are read).
     */
    class TypeRegistry {

        public:
            void add(const RevLanguage::TypeSpec& typeSpec, int maxDimension = -1) {

                std::string base;
                int dimension;
                splitType(typeSpec.getType(), base, dimension);
                if (base.empty() == true || base == "RevObject" || base == "void")
                    return;

                // walk down to the element type
                const RevLanguage::TypeSpec* element = &typeSpec;
                for (int i = 0; i < dimension && element != NULL; i++)
                    element = element->getElementTypeSpec();
                if (element != NULL && element->getType() == base && elementSpecs.find(base) == elementSpecs.end())
                    elementSpecs[base] = superclasses(*element);

                if (maxDimension < 0 || dimension <= maxDimension)
                    dimensions[base].insert(dimension);
            }

            json describe(void) const {

                json types = json::array();
                for (std::map<std::string, std::set<int> >::const_iterator it = dimensions.begin(); it != dimensions.end(); it++)
                    {
                    std::map<std::string, std::vector<std::string> >::const_iterator sup = elementSpecs.find(it->first);
                    for (std::set<int>::const_iterator d = it->second.begin(); d != it->second.end(); d++)
                        {
                        json j;
                        j["type"] = it->first;
                        j["dimension"] = *d;
                        j["superclasses"] = (sup != elementSpecs.end() ? sup->second : std::vector<std::string>());
                        types.push_back(j);
                        }
                    }
                return types;
            }

        private:
            std::map<std::string, std::set<int> >                 dimensions;
            std::map<std::string, std::vector<std::string> >      elementSpecs;
    };

    /**
     * Everything the Model Tool needs to know about RevBayes, as one JSON object:
     *
     *   "types"          variable types (type, dimension, superclasses)
     *   "distributions"  probability distributions for random variables
     *   "functions"      functions for deterministic variables
     *
     * Distributions and functions carry their Rev name, the type and dimension
     * of the variable they produce, a description from the RevBayes help and
     * their parameters.
     */
    inline std::string modelCatalog(void) {

        RevLanguage::Workspace& workspace = RevLanguage::Workspace::globalWorkspace();
        RevLanguage::FunctionTable& functionTable = workspace.getFunctionTable();
        const RevLanguage::TypeTable& typeTable = workspace.getTypeTable();

        TypeRegistry registry;

        // Types are offered as scalars, vectors and matrices. Higher dimensions
        // exist in RevBayes (and generic functions such as v() and rep() produce
        // them), but are only offered if a distribution produces them.
        const int maxDimension = 2;
        for (RevLanguage::TypeTable::const_iterator it = typeTable.begin(); it != typeTable.end(); it++)
            {
            if (it->second != NULL && it->second->isModelObject() == true)
                registry.add(it->second->getTypeSpec(), maxDimension);
            }

        // distributions
        json distributions = json::array();
        std::set<std::string> seen;
        std::set<std::string> distributionFunctionNames;
        for (auto it = functionTable.begin(); it != functionTable.end(); it++)
            {
            RevLanguage::ConstructorFunction* constructor = dynamic_cast<RevLanguage::ConstructorFunction*>(functionOf(it->second));
            if (constructor == NULL)
                continue;
            RevLanguage::Distribution* dist = dynamic_cast<RevLanguage::Distribution*>(constructor->getRevObject());
            if (dist == NULL)
                continue;

            // d<name>, p<name>, q<name> and r<name> are the density, cdf, quantile
            // and sampling functions of the distribution
            distributionFunctionNames.insert(dist->getDistributionFunctionName());
            std::vector<std::string> shortNames = dist->getDistributionFunctionAliases();
            distributionFunctionNames.insert(shortNames.begin(), shortNames.end());

            // the function table also lists the distribution under its aliases
            std::string revName = dist->getConstructorFunctionName();
            if (it->first != revName || revName.empty() == true || isalpha((unsigned char)revName[0]) == 0)
                continue;

            std::string domain;
            int domainDimension;
            splitType(dist->getVariableTypeSpec().getType(), domain, domainDimension);

            json j;
            j["name"] = revName;
            j["revName"] = revName;
            j["aliases"] = dist->getConstructorFunctionAliases();
            j["domain"] = domain;
            j["domainDimension"] = domainDimension;
            j["descriptiveString"] = helpDescription(revName);
            j["parameters"] = describeParameters(dist->getParameterRules());

            // overloads (same name, different signature) are kept; exact repeats are not
            if (seen.insert(j.dump()).second == true)
                {
                distributions.push_back(j);
                registry.add(dist->getVariableTypeSpec());
                }
            }

        // functions
        json functions = json::array();
        seen.clear();
        for (auto it = functionTable.begin(); it != functionTable.end(); it++)
            {
            RevLanguage::Function* function = functionOf(it->second);

            // procedures (readTrees, mcmc, constructors, ...) do not define model variables
            if (function == NULL || dynamic_cast<RevLanguage::Procedure*>(function) != NULL)
                continue;

            // The arithmetic and comparison operators are functions too, kept
            // in the table under an internal name (_add for +). They are
            // offered under that name; the GUI writes them as operators.
            static const std::set<std::string> operatorNames = { "_add", "_sub", "_mul", "_div", "_uminus",
                                                                 "_lt", "_le", "_eq", "_ne", "_ge", "_gt",
                                                                 "[]" };    // the element of a vector
            bool isOperator = (operatorNames.count(it->first) > 0);

            if (isOperator == false && (function->isProcedure() == true || function->isInternal() == true))
                continue;

            // skip aliases, and internal functions such as type conversions
            std::string revName = (isOperator == true ? it->first : function->getFunctionName());
            if (isOperator == false && (it->first != revName || revName.empty() == true || isalpha((unsigned char)revName[0]) == 0))
                continue;
            if (std::string("dpqr").find(revName[0]) != std::string::npos && distributionFunctionNames.count(revName.substr(1)) > 0)
                continue;

            std::string domain;
            int domainDimension;
            splitType(function->getReturnType().getType(), domain, domainDimension);
            if (domain.empty() == true || domain == "RevObject" || domain == "void")
                continue;

            json j;
            j["name"] = revName;
            j["revName"] = revName;
            j["aliases"] = function->getFunctionNameAliases();
            j["domain"] = domain;
            j["domainDimension"] = domainDimension;
            j["descriptiveString"] = helpDescription(revName);
            j["parameters"] = describeParameters(function->getArgumentRules());

            // operators on text (joining strings) are not part of a model
            if (isOperator == true)
                {
                bool onText = (domain == "String");
                for (json::iterator p = j["parameters"].begin(); p != j["parameters"].end(); p++)
                    if ((*p)["type"] == "String")
                        onText = true;
                if (onText == true)
                    continue;
                }

            if (seen.insert(j.dump()).second == true)
                {
                functions.push_back(j);
                registry.add(function->getReturnType(), maxDimension);
                }
            }

        // Moves and monitors. Their constructors are procedures; the parameters
        // say which variables a move can be applied to.
        json moves = json::array();
        json monitors = json::array();
        seen.clear();
        for (auto it = functionTable.begin(); it != functionTable.end(); it++)
            {
            RevLanguage::ConstructorFunction* constructor = dynamic_cast<RevLanguage::ConstructorFunction*>(functionOf(it->second));
            if (constructor == NULL)
                continue;
            RevLanguage::RevObject* object = constructor->getRevObject();
            bool isMove = (dynamic_cast<RevLanguage::Move*>(object) != NULL);
            bool isMonitor = (dynamic_cast<RevLanguage::Monitor*>(object) != NULL);
            if (isMove == false && isMonitor == false)
                continue;
            std::string revName = constructor->getFunctionName();
            if (it->first != revName)
                continue;

            json j;
            j["name"] = revName;
            j["revName"] = revName;
            j["domain"] = (isMove ? "Move" : "Monitor");
            j["domainDimension"] = 0;
            j["descriptiveString"] = helpDescription(revName);
            j["parameters"] = describeParameters(object->getParameterRules());
            // the other names a move goes by (mvFossilTimeSlideUniform)
            j["aliases"] = constructor->getFunctionNameAliases();
            if (seen.insert(j.dump()).second == true)
                (isMove ? moves : monitors).push_back(j);
            }

        // The methods of variables: what can be asked of a variable of a type
        // (tree.treeLength()). Each is given as a function whose first
        // parameter, "of", is the variable; a method that several types have
        // is listed once, accepting all of them.
        std::map<std::string, json> methodsByKey;
        std::vector<std::string> methodOrder;
        struct MethodCollector {
            static void add(std::map<std::string, json>& byKey, std::vector<std::string>& order,
                            const RevLanguage::MethodTable& table, const std::string& ownerType) {
                std::string ownerBase;
                int ownerDimension;
                splitType(ownerType, ownerBase, ownerDimension);
                if (ownerBase.empty() == true || ownerBase == "RevObject")
                    return;
                for (auto it = table.begin(); it != table.end(); it++)
                    {
                    const RevLanguage::Function* function = functionOf(it->second);
                    if (function == NULL || it->first.empty() == true || isalpha((unsigned char)it->first[0]) == 0)
                        continue;
                    std::string domain;
                    int domainDimension;
                    splitType(function->getReturnType().getType(), domain, domainDimension);
                    if (domain.empty() == true || domain == "RevObject" || domain == "void")
                        continue;
                    json arguments = describeParameters(function->getArgumentRules());
                    std::string key = it->first + "|" + function->getReturnType().getType() + "|" + arguments.dump();
                    json accepted;
                    accepted["type"] = ownerBase;
                    accepted["dimension"] = ownerDimension;
                    std::map<std::string, json>::iterator found = byKey.find(key);
                    if (found == byKey.end())
                        {
                        json of;
                        of["name"] = "of";
                        of["type"] = ownerBase;
                        of["dimension"] = ownerDimension;
                        of["descriptiveString"] = "The variable the method is of.";
                        of["isOptional"] = false;
                        of["acceptedTypes"] = json::array({ accepted });
                        json parameters = json::array({ of });
                        for (json::iterator a = arguments.begin(); a != arguments.end(); a++)
                            parameters.push_back(*a);
                        json j;
                        j["name"] = "." + it->first;
                        j["revName"] = "." + it->first;
                        j["domain"] = domain;
                        j["domainDimension"] = domainDimension;
                        j["descriptiveString"] = "";
                        j["parameters"] = parameters;
                        byKey[key] = j;
                        order.push_back(key);
                        }
                    else
                        {
                        json& types = found->second["parameters"][0]["acceptedTypes"];
                        bool known = false;
                        for (json::iterator t = types.begin(); t != types.end(); t++)
                            if ((*t)["type"] == ownerBase && (*t)["dimension"] == ownerDimension)
                                known = true;
                        if (known == false)
                            types.push_back(accepted);
                        }
                    }
            }
        };
        for (RevLanguage::TypeTable::const_iterator it = typeTable.begin(); it != typeTable.end(); it++)
            {
            if (it->second == NULL || it->second->isModelObject() == false)
                continue;
            try
                {
                MethodCollector::add(methodsByKey, methodOrder, it->second->getMethods(), it->second->getTypeSpec().getType());
                }
            catch (...)
                {
                }
            }
        // (The methods a distribution adds to its variable are not asked for:
        // a distribution that has not been given its parameters cannot always
        // say what they are without reading those parameters, and fails.
        // Those that models use are listed in the application itself.)
        json methods = json::array();
        for (size_t i = 0; i < methodOrder.size(); i++)
            methods.push_back(methodsByKey[methodOrder[i]]);

        json catalog;
        catalog["methods"] = methods;
        catalog["moves"] = moves;
        catalog["monitors"] = monitors;
        catalog["types"] = registry.describe();
        catalog["distributions"] = distributions;
        catalog["functions"] = functions;
        return catalog.dump();
    }

}

#endif /* CoreIntrospection_hpp */
