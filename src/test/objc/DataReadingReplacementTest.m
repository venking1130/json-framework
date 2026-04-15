/*
 Copyright (c) 2015, Stig Brautaset.
 All rights reserved.

 Redistribution and use in source and binary forms, with or without
 modification, are permitted provided that the following conditions are
 met:

   Redistributions of source code must retain the above copyright
   notice, this list of conditions and the following disclaimer.

   Redistributions in binary form must reproduce the above copyright
   notice, this list of conditions and the following disclaimer in the
   documentation and/or other materials provided with the distribution.

   Neither the name of the the author nor the names of its contributors
   may be used to endorse or promote products derived from this software
   without specific prior written permission.

 THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS
 IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED
 TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A
 PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
 HOLDER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
 SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT
 LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
 DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
 THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
 (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
 OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 */

/*
 These tests verify that dataWithContentsOfFile: (which replaced the
 deprecated dataWithContentsOfMappedFile:) handles edge cases correctly.

 dataWithContentsOfMappedFile: memory-maps the file, which can lead to
 unexpected behavior with empty files, files deleted after opening, and
 other edge cases. dataWithContentsOfFile: reads the file contents into
 memory immediately, providing more predictable behavior.
 */

#import "SBJson4.h"

@interface DataReadingReplacementTest : XCTestCase
@end

@implementation DataReadingReplacementTest {
    SBJson4ValueBlock block;
    SBJson4ErrorBlock eh;
    NSString *tempDir;
}

- (void)setUp {
    block = ^(id obj, BOOL *stop) {};
    eh = ^(NSError *e) {};

    // Create a temporary directory for test files
    tempDir = [NSTemporaryDirectory() stringByAppendingPathComponent:
               [[NSUUID UUID] UUIDString]];
    [[NSFileManager defaultManager] createDirectoryAtPath:tempDir
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];
}

- (void)tearDown {
    // Clean up temp directory
    [[NSFileManager defaultManager] removeItemAtPath:tempDir error:nil];
}

#pragma mark - Empty file handling

/*
 dataWithContentsOfMappedFile: could return nil for empty files on some
 platforms because there is nothing to memory-map. dataWithContentsOfFile:
 consistently returns a non-nil, zero-length NSData for empty files.
 */
- (void)testEmptyFileReturnsNonNilEmptyData {
    NSString *emptyFile = [tempDir stringByAppendingPathComponent:@"empty.json"];
    [[NSFileManager defaultManager] createFileAtPath:emptyFile
                                            contents:[NSData data]
                                          attributes:nil];

    NSData *data = [NSData dataWithContentsOfFile:emptyFile];
    XCTAssertNotNil(data, @"dataWithContentsOfFile: should return non-nil for an empty file");
    XCTAssertEqual(data.length, (NSUInteger)0,
                   @"dataWithContentsOfFile: should return zero-length data for an empty file");
}

/*
 Verify that parsing an empty file with the JSON parser results in a
 waiting-for-data status rather than a crash or unexpected error.
 */
- (void)testEmptyFileParsingReturnsWaitingStatus {
    NSString *emptyFile = [tempDir stringByAppendingPathComponent:@"empty.json"];
    [[NSFileManager defaultManager] createFileAtPath:emptyFile
                                            contents:[NSData data]
                                          attributes:nil];

    id parser = [SBJson4Parser parserWithBlock:block
                                allowMultiRoot:NO
                               unwrapRootArray:NO
                                  errorHandler:eh];

    NSData *data = [NSData dataWithContentsOfFile:emptyFile];
    XCTAssertNotNil(data);

    SBJson4ParserStatus status = [parser parse:data];
    XCTAssertEqual(status, SBJson4ParserWaitingForData,
                   @"Parsing empty data should return waiting-for-data status");
}

#pragma mark - Non-existent file handling

- (void)testNonExistentFileReturnsNil {
    NSString *bogusPath = [tempDir stringByAppendingPathComponent:@"does_not_exist.json"];

    NSData *data = [NSData dataWithContentsOfFile:bogusPath];
    XCTAssertNil(data, @"dataWithContentsOfFile: should return nil for non-existent file");
}

/*
 Verify that nil data from a non-existent file does not crash the parser
 when guarded by a nil check (as done in the production code).
 */
- (void)testNonExistentFileDoesNotCrashParser {
    NSString *bogusPath = [tempDir stringByAppendingPathComponent:@"does_not_exist.json"];

    NSData *data = [NSData dataWithContentsOfFile:bogusPath];
    XCTAssertNil(data);

    // The existing test code guards with XCTAssertNotNil before parsing.
    // Verify the guard pattern works correctly.
    if (data) {
        id parser = [SBJson4Parser parserWithBlock:block
                                    allowMultiRoot:NO
                                   unwrapRootArray:NO
                                      errorHandler:eh];
        [parser parse:data];
        XCTFail(@"Should not reach here since data is nil");
    }
}

#pragma mark - File deleted after reading

/*
 dataWithContentsOfMappedFile: memory-maps the file, keeping a reference
 to the file descriptor. If the file is deleted while being used, the
 memory-mapped data may become invalid or cause unexpected behavior.

 dataWithContentsOfFile: reads file contents into memory immediately, so
 the data remains valid even after the source file is deleted.
 */
- (void)testFileContentsSurviveDeletion {
    NSString *path = [tempDir stringByAppendingPathComponent:@"deleteme.json"];
    NSData *original = [@"{\"key\":\"value\"}" dataUsingEncoding:NSUTF8StringEncoding];
    [original writeToFile:path atomically:YES];

    // Read file contents into memory
    NSData *data = [NSData dataWithContentsOfFile:path];
    XCTAssertNotNil(data);

    // Delete the file
    [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
    XCTAssertFalse([[NSFileManager defaultManager] fileExistsAtPath:path],
                   @"File should be deleted");

    // Data should still be valid and parseable
    XCTAssertEqual(data.length, original.length,
                   @"In-memory data should retain its length after file deletion");

    __block id parsedObject = nil;
    SBJson4ValueBlock valueBlock = ^(id obj, BOOL *stop) {
        parsedObject = obj;
    };

    id parser = [SBJson4Parser parserWithBlock:valueBlock
                                allowMultiRoot:NO
                               unwrapRootArray:NO
                                  errorHandler:eh];

    SBJson4ParserStatus status = [parser parse:data];
    XCTAssertEqual(status, SBJson4ParserComplete,
                   @"Parsing should complete successfully even after source file is deleted");
    XCTAssertNotNil(parsedObject, @"Parser should produce a valid object");
    XCTAssertTrue([parsedObject isKindOfClass:[NSDictionary class]]);
    XCTAssertEqualObjects(parsedObject[@"key"], @"value");
}

#pragma mark - File modified after reading

/*
 With dataWithContentsOfMappedFile:, modifications to the underlying file
 could be reflected in the mapped data, leading to corrupted or
 inconsistent JSON parsing. dataWithContentsOfFile: takes a snapshot,
 so modifications to the file do not affect already-read data.
 */
- (void)testFileContentsUnaffectedBySubsequentModification {
    NSString *path = [tempDir stringByAppendingPathComponent:@"modify.json"];
    NSData *original = [@"[1,2,3]" dataUsingEncoding:NSUTF8StringEncoding];
    [original writeToFile:path atomically:YES];

    // Read file contents into memory
    NSData *data = [NSData dataWithContentsOfFile:path];
    XCTAssertNotNil(data);

    // Overwrite the file with different content
    NSData *modified = [@"[999]" dataUsingEncoding:NSUTF8StringEncoding];
    [modified writeToFile:path atomically:YES];

    // The in-memory data should still reflect the original content
    __block id parsedObject = nil;
    SBJson4ValueBlock valueBlock = ^(id obj, BOOL *stop) {
        parsedObject = obj;
    };

    id parser = [SBJson4Parser parserWithBlock:valueBlock
                                allowMultiRoot:NO
                               unwrapRootArray:NO
                                  errorHandler:eh];

    SBJson4ParserStatus status = [parser parse:data];
    XCTAssertEqual(status, SBJson4ParserComplete);
    XCTAssertNotNil(parsedObject);
    XCTAssertTrue([parsedObject isKindOfClass:[NSArray class]]);
    XCTAssertEqual([parsedObject count], (NSUInteger)3,
                   @"Should parse original [1,2,3], not modified [999]");
    XCTAssertEqualObjects(parsedObject[0], @1);
    XCTAssertEqualObjects(parsedObject[1], @2);
    XCTAssertEqualObjects(parsedObject[2], @3);
}

#pragma mark - Streaming with dataWithContentsOfFile:

/*
 Verify that dataWithContentsOfFile: works correctly in the streaming
 scenario from the original commit—reading multiple chunk files and
 feeding them to a multi-root parser.
 */
- (void)testChunkedStreamingWithDataWithContentsOfFile {
    // Create multiple chunk files simulating streamed data
    NSString *chunk1 = [tempDir stringByAppendingPathComponent:@"chunk1.json"];
    NSString *chunk2 = [tempDir stringByAppendingPathComponent:@"chunk2.json"];
    NSString *chunk3 = [tempDir stringByAppendingPathComponent:@"chunk3.json"];

    [@"{\"a\":1}" writeToFile:chunk1 atomically:YES encoding:NSUTF8StringEncoding error:nil];
    [@"{\"b\":2}" writeToFile:chunk2 atomically:YES encoding:NSUTF8StringEncoding error:nil];
    [@"{\"c\":3}" writeToFile:chunk3 atomically:YES encoding:NSUTF8StringEncoding error:nil];

    __block NSUInteger objectCount = 0;
    SBJson4ValueBlock countBlock = ^(id obj, BOOL *stop) {
        if ([obj isKindOfClass:[NSDictionary class]])
            objectCount++;
    };

    __block NSError *parseError = nil;
    SBJson4ErrorBlock errorBlock = ^(NSError *e) { parseError = e; };

    id parser = [SBJson4Parser multiRootParserWithBlock:countBlock errorHandler:errorBlock];

    NSArray *chunks = @[chunk1, chunk2, chunk3];
    for (NSString *file in chunks) {
        NSData *data = [NSData dataWithContentsOfFile:file];
        XCTAssertNotNil(data, @"dataWithContentsOfFile: should successfully read %@", file);
        SBJson4ParserStatus status = [parser parse:data];
        XCTAssertEqual(status, SBJson4ParserWaitingForData,
                       @"Parser should be waiting for more data after chunk: %@", file);
    }

    XCTAssertNil(parseError, @"No parse errors should have occurred");
    XCTAssertEqual(objectCount, (NSUInteger)3,
                   @"Should have parsed 3 JSON objects from 3 chunk files");
}

#pragma mark - Large data handling

/*
 dataWithContentsOfMappedFile: relies on mmap which can fail for certain
 file sizes or under memory pressure. dataWithContentsOfFile: performs a
 standard read, which is more robust for typical JSON payloads.
 */
- (void)testLargeJsonFileReadAndParse {
    // Build a JSON array with many objects
    NSMutableString *json = [NSMutableString stringWithString:@"["];
    NSUInteger numObjects = 1000;
    for (NSUInteger i = 0; i < numObjects; i++) {
        if (i > 0) [json appendString:@","];
        [json appendFormat:@"{\"index\":%lu,\"data\":\"padding string for size\"}", (unsigned long)i];
    }
    [json appendString:@"]"];

    NSString *path = [tempDir stringByAppendingPathComponent:@"large.json"];
    [json writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];

    NSData *data = [NSData dataWithContentsOfFile:path];
    XCTAssertNotNil(data);
    XCTAssertTrue(data.length > 0);

    __block id parsedObject = nil;
    SBJson4ValueBlock valueBlock = ^(id obj, BOOL *stop) {
        parsedObject = obj;
    };

    __block NSError *parseError = nil;
    SBJson4ErrorBlock errorBlock = ^(NSError *e) { parseError = e; };

    id parser = [SBJson4Parser parserWithBlock:valueBlock
                                allowMultiRoot:NO
                               unwrapRootArray:NO
                                  errorHandler:errorBlock];

    SBJson4ParserStatus status = [parser parse:data];
    XCTAssertEqual(status, SBJson4ParserComplete);
    XCTAssertNil(parseError);
    XCTAssertNotNil(parsedObject);
    XCTAssertTrue([parsedObject isKindOfClass:[NSArray class]]);
    XCTAssertEqual([parsedObject count], numObjects);
}

@end
