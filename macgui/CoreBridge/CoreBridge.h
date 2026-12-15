#import <Foundation/Foundation.h>


@interface CoreBridge : NSObject {
    
}

/// The variable types, distributions and functions that RevBayes offers for
/// building models, as one JSON object. See CoreIntrospection.hpp.
- (NSString*)getModelCatalog;
- (NSMutableArray*)getPalletItems;
- (NSMutableArray*)getVariablesFromCore;
- (NSMutableArray*)readMatrixFrom:(NSString*)fileToRead;
- (int)sendParser:(NSString*)theCommand;

/// Run a file of Rev commands in the core. Returns 0 if it ran without error.
/// Blocks until the script has finished, so call it off the main thread for
/// anything that takes time.
- (int)sourceFile:(NSString*)path;

/// Whether the RevBayes core the program was built with can calculate on several threads
/// (its option numThreads, which version 1.4.2 does not have). A script that is run with
/// sourceFile starts with one thread, and asks for more with setOption("numThreads", n).
+ (BOOL)coreHasThreads;

/// What RevBayes has printed (results, warnings, error messages) since this
/// was last called.
- (NSString*)takeOutput;
- (void)startCore;

/// The version of the RevBayes core that the program was built with, and where and when
/// that core was built: for example "1.5.0-preview (development, 0a1b2c, 2026-12-03)".
- (NSString*)coreVersion;

@end
