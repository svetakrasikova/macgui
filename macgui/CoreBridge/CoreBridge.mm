//
//  CoreBridge.mm
//  macgui
//
//  Created by Svetlana Krasikova on 10/14/19.
//  Copyright © 2019 Svetlana Krasikova. All rights reserved.
//

#import <Foundation/Foundation.h>
#import "AppKit/AppKit.h"
#import "CoreBridge.h"
#import "macgui-Swift.h"

#include <iostream>
#include <mutex>
#include <optional>
#include <string>
#include <vector>
#include <type_traits>
#include <utility>
#include "ConstructorFunction.h"
#include "RbSettings.h"
#include "RevLanguageMain.h"
#include "RlCommandLineOutputStream.h"
#include "RlUserInterfaceOutputStream.h"
#include "RbException.h"
#include "RlDistribution.h"
#include "RlUserInterface.h"
#include "CharacterState.h"
#include "AbstractCharacterData.h"
#include "HomologousDiscreteCharacterData.h"
#include "ModelVector.h"
#include "NclReader.h"
#include "Parser.h"
#include "RbFileManager.h"
#include "RbVersion.h"
#include "RevNullObject.h"
#include "RlAminoAcidState.h"
#include "RlFunction.h"
#include "RlMove.h"
#include "DnaState.h"
#include "RlDnaState.h"
#include "RlRnaState.h"
#include "RlStandardState.h"
#include "Workspace.h"
#include "WorkspaceVector.h"
#include "RlAbstractCharacterData.h"
#include "RlNonHomologousDiscreteCharacterData.h"
#include "RlContinuousCharacterData.h"
#include "nlohmann-json.h"
#include "CoreIntrospection.hpp"

using json = nlohmann::json;



/**
 * Receives what RevBayes prints for the user. The text is still written to
 * standard output, and is also kept so that the GUI can show it.
 */
class CapturingOutputStream : public UserInterfaceOutputStream {

    public:
        void output(const std::string& o) const {
            std::cout << o;
            std::lock_guard<std::mutex> lock(mutex);
            text += o;
        }
        void outputEndOfLine(void) const {
            std::cout << std::endl;
            std::lock_guard<std::mutex> lock(mutex);
            text += "\n";
        }
        std::string take(void) {
            std::lock_guard<std::mutex> lock(mutex);
            std::string taken;
            taken.swap(text);
            return taken;
        }

    private:
        mutable std::mutex      mutex;
        mutable std::string     text;
};

static CapturingOutputStream* coreOutput = NULL;

/// The core is a single interpreter: only one command may run at a time.
static NSRecursiveLock* coreLock(void) {
    static NSRecursiveLock* lock = [[NSRecursiveLock alloc] init];
    return lock;
}

@implementation CoreBridge : NSObject

- (NSMutableArray*)getVariablesFromCore {

    // query the workspace for all REV language components
    RevLanguage::Workspace& myWorkspace = RevLanguage::Workspace::globalWorkspace();
    std::map<std::string, RevLanguage::RevObject*> list = myWorkspace.getTypeTable();
    
    // construct the list of variables for the random variable and constants pallets
    NSMutableArray* variables = [NSMutableArray array];
    for (std::map<std::string, RevLanguage::RevObject*>::iterator it = list.begin(); it != list.end(); it++)
        {
        RevLanguage::AbstractModelObject* varPtr = dynamic_cast<RevLanguage::AbstractModelObject*>(it->second);
        if (varPtr != NULL)
            {
            // is it a vector of a scalar?
            bool isVector = false;
            RevLanguage::Container* containerPtr = dynamic_cast<RevLanguage::Container*>(it->second);
            if (containerPtr != NULL)
                isVector = true;

            // if it's a vector, find the base class
            std::string baseName = "";
            for (size_t i=0; i<it->first.size(); i++)
                {
                if (it->first[i] != '[' && it->first[i] != ']')
                    baseName += it->first[i];
                }
            RevLanguage::AbstractModelObject* baseObj = NULL;
            std::map<std::string, RevLanguage::RevObject*>::iterator itf = list.find(baseName);
            if (itf != list.end())
                baseObj = dynamic_cast<RevLanguage::AbstractModelObject*>(itf->second);
            
            std::string vType = varPtr->getType();
            size_t n = std::count(vType.begin(), vType.end(), '['); // dimension of variable

            // get information on the variable
            std::string varName = (it)->first;

            // fillout JSON string
            json j;
            j["type"] = baseName;
            j["symbol"] = "";
            j["dimension"] = n;
            std::string jsonStr = j.dump();

            [variables addObject: [NSString stringWithUTF8String:jsonStr.c_str()]];
            }
        }
    NSLog(@"%@", variables);
    return variables;
}

- (NSString*)getModelCatalog {

    [self startCore];
    try
        {
        std::string catalog = CoreIntrospection::modelCatalog();
        return [NSString stringWithUTF8String:catalog.c_str()];
        }
    catch (...)
        {
        NSLog(@"Could not read the model catalog from the RevBayes core.");
        return @"";
        }
}

- (NSMutableArray*)getPalletItems {

    NSMutableArray* palletItems = [NSMutableArray array];

    RevLanguage::Workspace& myWorkspace = RevLanguage::Workspace::globalWorkspace();
    std::map<std::string, RevLanguage::RevObject*> list = myWorkspace.getTypeTable();
    
    // construct the list of variables for the random variable and constants pallets
    for (std::map<std::string, RevLanguage::RevObject*>::iterator it = list.begin(); it != list.end(); it++)
        {
        RevLanguage::AbstractModelObject* varPtr = dynamic_cast<RevLanguage::AbstractModelObject*>(it->second);
        if (varPtr != NULL)
            {
            // is it a vector of a scalar?
            bool isVector = false;
            RevLanguage::Container* containerPtr = dynamic_cast<RevLanguage::Container*>(it->second);
            if (containerPtr != NULL)
                isVector = true;

            // if it's a vector, find the base class
            std::string baseName = "";
            for (size_t i=0; i<it->first.size(); i++)
                {
                if (it->first[i] != '[' && it->first[i] != ']')
                    baseName += it->first[i];
                }
            RevLanguage::AbstractModelObject* baseObj = NULL;
            std::map<std::string, RevLanguage::RevObject*>::iterator itf = list.find(baseName);
            if (itf != list.end())
                baseObj = dynamic_cast<RevLanguage::AbstractModelObject*>(itf->second);
            
            std::string vType     = varPtr->getType();
            size_t n              = std::count(vType.begin(), vType.end(), '['); // dimension of variable

            // get information on the variable
            std::string varName = (it)->first;

            // fillout JSON string
            json j;
            j["type"] = "Variable";
            j["name"] = baseName;
            j["dimension"] = n;
            std::string jsonStr = j.dump();

            [palletItems addObject: [NSString stringWithUTF8String:jsonStr.c_str()]];
            }
        }

    // construct the list of moves
    for (std::map<std::string, RevLanguage::RevObject*>::iterator it = list.begin(); it != list.end(); it++)
        {
        RevLanguage::Move* movePtr = dynamic_cast<RevLanguage::Move*>(it->second);
        if (movePtr != NULL)
            {
            // it's a move!
            
            // get information on the move
            std::string moveName = (it)->first;
            std::string s = "Move_";
            std::string::size_type i = moveName.find(s);
            if (i != std::string::npos)
               moveName.erase(i, s.length());
            
            // fillout JSON string
            std::string jsonStr = "{";
            jsonStr += "\"type\": \"Move\", ";
            jsonStr += "\"name\": \"";
            jsonStr += moveName + "\", ";
            jsonStr += "\"dimension\": 0";
            jsonStr += "}";

            [palletItems addObject: [NSString stringWithUTF8String:jsonStr.c_str()]];
            }
        }
        
        
    // construct the list of distributions
    RevLanguage::FunctionTable& funcList = myWorkspace.getFunctionTable();
    for (auto it = funcList.begin(); it != funcList.end(); it++)
        {
        RevLanguage::ConstructorFunction* conFunc = dynamic_cast<RevLanguage::ConstructorFunction*>(functionOf(it->second));
        std::cout << it->first << std::endl;
        if (conFunc != NULL)
            {
//            std::cout << "   " << it->first << std::endl;
            RevLanguage::RevObject* revObj = conFunc->getRevObject();
            RevLanguage::Distribution* distPtr = dynamic_cast<RevLanguage::Distribution*>(revObj);
            if (distPtr != NULL)
                {
                // it's a distribution!

                // get information on the distribution
                std::string distName = (it)->first;
                std::string s = "dn";
                std::string::size_type i = distName.find(s);
                if (i != std::string::npos)
                   distName.erase(i, s.length());
                    
                    
                    
                std::string constructorName = distPtr->getConstructorFunctionName();
                std::string distributionName = distPtr->getDistributionFunctionName();
                std::vector<std::string> aliases = distPtr->getDistributionFunctionAliases();
                TypeSpec typeSpec = distPtr->getVariableTypeSpec();
                MemberRules memberRules = distPtr->getParameterRules();

                std::cout << "   constructorName  = " << constructorName << std::endl;
                std::cout << "   distributionName = " << distributionName << std::endl;
                std::cout << "   typeSpec         = " << typeSpec << std::endl;
                std::cout << "   memberRules      = " << &memberRules << std::endl;
                std::cout << "   aliases          = ";
                for (int i=0; i<aliases.size(); i++)
                    std::cout << aliases[i] << " ";
                std::cout << std::endl;



                // fillout JSON string
                std::string jsonStr = "{";
                jsonStr += "\"type\": \"Distribution\", ";
                jsonStr += "\"name\": \"";
                jsonStr += distName + "\", ";
                jsonStr += "\"dimension\": 0";
                jsonStr += "}";

                [palletItems addObject: [NSString stringWithUTF8String:jsonStr.c_str()]];
                }
            }
       }


    // construct the list of functions
    for (auto it = funcList.begin(); it != funcList.end(); it++)
        {
        auto funcs = funcList.findFunctions(it->first);
        //std::cout << it->first << " " << funcs.size() << std::endl;
        }


    return palletItems;
}

- (void)startCore {
    
    static bool isStarted = false;
    if (isStarted == true)
        return;
    isStarted = true;

    // continue on error, do not echo commands, print the RevBayes header
    RevLanguageMain rl = RevLanguageMain(true, false, false);
    coreOutput = new CapturingOutputStream();
    RevLanguage::UserInterface::userInterface().setOutputStream( coreOutput );
    std::vector<std::string> expressions;
    std::vector<std::string> rb_args;
    rl.startRevLanguageEnvironment(expressions, std::nullopt, rb_args);
}

- (NSString*)coreVersion {

    RbVersion version;
    std::string text = version.getVersion() + " (" + version.getGitBranch() + ", " + version.getGitCommit() + ", " + version.getDate() + ")";
    return [NSString stringWithUTF8String:text.c_str()];
}

- (int)sendParser:(NSString*)theCommand {

    [self startCore];
    [coreLock() lock];
    int result = 1;
    try
        {
        std::string commandLine( [theCommand UTF8String] );
        result = RevLanguage::Parser::getParser().processCommand(commandLine, RevLanguage::Workspace::userWorkspacePtr());
        }
    catch (RbException& e)
        {
        RevLanguage::UserInterface::userInterface().output("Error: " + e.getMessage());
        }
    catch (std::exception& e)
        {
        RevLanguage::UserInterface::userInterface().output(std::string("Error: ") + e.what());
        }
    catch (...)
        {
        RevLanguage::UserInterface::userInterface().output("Error: unknown exception.");
        }
    [coreLock() unlock];
    return result;
    
}

// The settings of RevBayes have a number of threads in the versions after 1.4.2. HasThreads tells
// whether the version this is compiled with has it, and useOneThread sets it to 1 if so.
template <class Settings, class = void>
struct HasThreads : std::false_type {};
template <class Settings>
struct HasThreads<Settings, std::void_t<decltype(std::declval<Settings&>().setNumThreads(1))>> : std::true_type {};

template <class Settings>
static void useOneThread(Settings& settings) {
    if constexpr (HasThreads<Settings>::value)
        settings.setNumThreads(1);
}

+ (BOOL)coreHasThreads {

    return HasThreads<RbSettings>::value ? YES : NO;
}

- (int)sourceFile:(NSString*)path {

    // The lines are given to the parser in turn, as when a script is typed
    // in, so that the first error stops the script and is reported.
    NSError* error = nil;
    NSString* contents = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:&error];
    if (contents == nil)
        {
        [self startCore];
        RevLanguage::UserInterface::userInterface().output("Error: could not read the script " + std::string([path UTF8String]));
        return 1;
        }

    // As RevBayes does for a script file: a statement that is not yet
    // complete (an open loop, say) is extended with the following lines.
    [coreLock() lock];
    // (the number of threads is that of the script, not that of the script that was run before it)
    useOneThread(RbSettings::userSettings());
    int result = 0;
    NSString* command = @"";
    for (NSString* line in [contents componentsSeparatedByString:@"\n"])
        {
        command = (result == 1 ? [NSString stringWithFormat:@"%@\n%@", command, line] : line);
        result = [self sendParser:command];
        if (result == 2)
            {
            // say which statement RevBayes could not carry out
            NSString* statement = [command stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            RevLanguage::UserInterface::userInterface().output("The statement that failed: " + std::string([statement UTF8String]));
            break;
            }
        }
    [coreLock() unlock];
    if (result == 1)
        RevLanguage::UserInterface::userInterface().output("Error: the script ends in the middle of a statement.");
    return (result == 0 ? 0 : 1);
}

- (NSString*)takeOutput {

    if (coreOutput == NULL)
        return @"";
    NSString* text = [NSString stringWithUTF8String:coreOutput->take().c_str()];
    return (text != nil ? text : @"");
}

- (NSMutableArray*)readMatrixFrom:(NSString*)fileToRead {

    [self startCore];
    [coreLock() lock];
    NSMutableArray* matrices = [self readMatrixWhileLockedFrom:fileToRead];
    [coreLock() unlock];
    return matrices;
}

- (NSMutableArray*)readMatrixWhileLockedFrom:(NSString*)fileToRead {
    
    std::string variableName = RevLanguage::Workspace::userWorkspace().generateUniqueVariableName();
    NSString* nsVariableName = [NSString stringWithCString:variableName.c_str() encoding:NSUTF8StringEncoding];
    const char* cmdAsCStr = [fileToRead UTF8String];
    std::string cmdAsStlStr = cmdAsCStr;
    std::string line = variableName + " = readCharacterData(\"" + cmdAsStlStr + "\",alwaysReturnAsVector=TRUE)";
    int coreResult = RevLanguage::Parser::getParser().processCommand(line, RevLanguage::Workspace::userWorkspacePtr());
    if (coreResult != 0)
        {
        [self eraseVariableFromCore:nsVariableName];
        return [NSMutableArray array];
        }
    const RevLanguage::RevObject& dv = RevLanguage::Workspace::userWorkspace().getRevObject(variableName);
    if ( dv == RevLanguage::RevNullObject::getInstance() )
        [self eraseVariableFromCore:nsVariableName];
    
    const WorkspaceVector<RevObject> *dnc = dynamic_cast<const WorkspaceVector<RevObject> *>( &dv );

    NSMutableArray* jsonStringArray = [NSMutableArray array];
    if (dnc != NULL)
        {
        for (int i=0; i<(int)dnc->size(); i++)
            {
            std::string jsonStr = "";
            const RevBayesCore::AbstractCharacterData* cd = NULL;

            if ( dynamic_cast<const ModelObject<RevBayesCore::AbstractHomologousDiscreteCharacterData> *>( &((*dnc)[i] ) ) != NULL )
                {
                cd = &dynamic_cast<const ModelObject<RevBayesCore::AbstractHomologousDiscreteCharacterData> *>( &((*dnc)[i] ) )->getValue();
                }
            else if ( dynamic_cast<const ModelObject<RevBayesCore::AbstractNonHomologousDiscreteCharacterData> *>( &((*dnc)[i] ) ) != NULL )
                {
                cd = &dynamic_cast<const ModelObject<RevBayesCore::AbstractNonHomologousDiscreteCharacterData> *>( &((*dnc)[i] ) )->getValue();
                }
            else if ( dynamic_cast<const ModelObject<RevBayesCore::ContinuousCharacterData> *>( &((*dnc)[i] ) ) != NULL )
                {
                cd = &dynamic_cast<const ModelObject<RevBayesCore::ContinuousCharacterData> *>( &((*dnc)[i] ) )->getValue();
                }
            else
                {
                [self eraseVariableFromCore:nsVariableName];
                return [NSMutableArray array];
                }
            
            // homology must be established for Standard and Continuous data types
            if (cd->isHomologyEstablished() == false && (cd->getDataType() == "Continuous" || cd->getDataType() == "Standard"))
                {
                [self eraseVariableFromCore:nsVariableName];
                return [NSMutableArray array];
                }
        
            jsonStr += cd->getJsonRepresentation();
            // A file from an older Mac can have names with letters that are not UTF-8 (an
            // accent, a curly quote, in Mac Roman): they are read as Mac Roman then. A
            // matrix that cannot be made into text at all is not read. (A nil string put
            // in the array would stop the program.)
            NSString* json = [NSString stringWithUTF8String:jsonStr.c_str()];
            if (json == nil)
                json = [[NSString alloc] initWithBytes:jsonStr.data() length:jsonStr.size() encoding:NSMacOSRomanStringEncoding];
            if (json == nil)
                {
                [self eraseVariableFromCore:nsVariableName];
                return [NSMutableArray array];
                }
            [jsonStringArray addObject: json ];
            }
        }
    else
        {
        [self eraseVariableFromCore:nsVariableName];
        return [NSMutableArray array];
        }

    // no errors, so we can return the JSON string representation
    [self eraseVariableFromCore:nsVariableName];

    return jsonStringArray;
}

- (void)eraseVariableFromCore:(NSString*)variableName  {
    std::string tempName = [variableName UTF8String];
    if ( RevLanguage::Workspace::userWorkspace().existsVariable(tempName) )
        RevLanguage::Workspace::userWorkspace().eraseVariable(tempName);
}

@end
