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

/// What RevBayes has printed (results, warnings, error messages) since this
/// was last called.
- (NSString*)takeOutput;
- (void)startCore;

@end
