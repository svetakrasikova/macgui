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
- (void)startCore;

@end
