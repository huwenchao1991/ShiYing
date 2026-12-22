// One-time, explicit enrollment on the Mac that builds ShiYing.
// No secret files, password arguments, global trust changes, or key export.
#import <Foundation/Foundation.h>
#import <Security/Security.h>

static void check(OSStatus status, NSString *stage) {
    if (status == errSecSuccess) return;
    NSString *why = CFBridgingRelease(SecCopyErrorMessageString(status, NULL));
    fprintf(stderr, "%s: %d %s\n", stage.UTF8String, (int)status, why.UTF8String);
    exit(2);
}
int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc != 3 || strcmp(argv[1], "--create-once") != 0) return 64;
        NSString *outDir = [NSString stringWithUTF8String:argv[2]];
        NSString *certPath = [outDir stringByAppendingPathComponent:@"signer.der"];
        NSString *config = [outDir stringByAppendingPathComponent:@"signer.cnf"];
        if ([NSFileManager.defaultManager fileExistsAtPath:certPath]) return 65;
        NSString *name = @"ShiYing Local Signing (local.hu.ShiYing)";
        NSString *keychainPath = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Keychains/login.keychain-db"];
        SecKeychainRef keychain = NULL;
        check(SecKeychainOpen(keychainPath.fileSystemRepresentation, &keychain), @"Open login keychain");
        SecKeychainStatus keychainStatus = 0;
        check(SecKeychainGetStatus(keychain, &keychainStatus), @"Read login keychain status");
        if (!(keychainStatus & kSecUnlockStateStatus)) { fprintf(stderr, "Login keychain is locked.\n"); return 66; }
        NSDictionary *existing = @{(__bridge id)kSecClass: (__bridge id)kSecClassCertificate,
                                   (__bridge id)kSecMatchSearchList: @[(__bridge id)keychain],
                                   (__bridge id)kSecMatchSubjectContains: name};
        OSStatus found = SecItemCopyMatching((__bridge CFDictionaryRef)existing, NULL);
        if (found == errSecSuccess) { fprintf(stderr, "Existing certificate found. No changes made.\n"); return 67; }
        if (found != errSecItemNotFound) check(found, @"Check existing identity");

        NSString *configText = @"[req]\nprompt=no\ndistinguished_name=dn\nx509_extensions=signing\n"
                                "[dn]\nCN=ShiYing Local Signing (local.hu.ShiYing)\n"
                                "[signing]\nbasicConstraints=critical,CA:FALSE\n"
                                "keyUsage=critical,digitalSignature\nextendedKeyUsage=critical,codeSigning\n"
                                "subjectKeyIdentifier=hash\n";
        if (![configText writeToFile:config atomically:YES encoding:NSUTF8StringEncoding error:NULL]) return 68;

        // The private key travels directly through a pipe to SecItemImport.
        NSTask *generator = [NSTask new];
        generator.executableURL = [NSURL fileURLWithPath:@"/usr/bin/openssl"];
        generator.arguments = @[@"req", @"-newkey", @"rsa:3072", @"-nodes", @"-x509", @"-sha256",
                                @"-batch", @"-days", @"3650", @"-config", config, @"-keyout", @"/dev/stdout",
                                @"-outform", @"DER", @"-out", certPath];
        NSPipe *pipe = [NSPipe pipe];
        generator.standardOutput = pipe;
        generator.standardError = [NSFileHandle fileHandleWithNullDevice];
        if (![generator launchAndReturnError:NULL]) return 69;
        NSData *privateData = [pipe.fileHandleForReading readDataToEndOfFile];
        [generator waitUntilExit];
        if (generator.terminationStatus != 0 || privateData.length == 0) { fprintf(stderr, "Certificate generation failed.\n"); return 70; }
        NSData *der = [NSData dataWithContentsOfFile:certPath];
        SecCertificateRef cert = der ? SecCertificateCreateWithData(NULL, (__bridge CFDataRef)der) : NULL;
        if (!cert) return 71;
        NSString *cn = CFBridgingRelease(SecCertificateCopySubjectSummary(cert));
        if (![cn isEqualToString:name]) return 72;

        SecTrustedApplicationRef signingTool = NULL;
        check(SecTrustedApplicationCreateFromPath("/usr/bin/codesign", &signingTool), @"Locate codesign");
        SecAccessRef access = NULL;
        check(SecAccessCreate((__bridge CFStringRef)name, (__bridge CFArrayRef)@[(__bridge id)signingTool], &access),
              @"Configure private key access");
        NSArray *usage = @[(__bridge id)kSecAttrCanSign];
        NSArray *attributes = @[(__bridge id)kSecAttrIsPermanent, (__bridge id)kSecAttrIsSensitive];
        SecItemImportExportKeyParameters params = {0};
        params.accessRef = access;
        params.keyUsage = (__bridge CFArrayRef)usage;
        params.keyAttributes = (__bridge CFArrayRef)attributes;
        params.flags = kSecKeyImportOnlyOne;
        SecExternalFormat format = kSecFormatUnknown;
        SecExternalItemType type = kSecItemTypePrivateKey;
        CFArrayRef added = NULL;
        check(SecItemImport((__bridge CFDataRef)privateData, CFSTR("pem"), &format, &type,
                            0, &params, keychain, &added), @"Import non-exportable signing key");
        check(SecCertificateAddToKeychain(cert, keychain), @"Add signing certificate");
        SecIdentityRef pair = NULL;
        check(SecIdentityCreateWithCertificate(keychain, cert, &pair), @"Confirm matching key and certificate");
        NSDictionary *props = CFBridgingRelease(SecKeyCopyAttributes((SecKeyRef)CFArrayGetValueAtIndex(added, 0)));
        printf("Created ShiYing identity. Keychain extractable flag: %s\n",
               [props[(__bridge id)kSecAttrIsExtractable] description].UTF8String ?: "not reported");
        CFRelease(pair);
        CFRelease(added);
        CFRelease(access);
        CFRelease(signingTool);
        CFRelease(cert);
        CFRelease(keychain);
    }
    return 0;
}
