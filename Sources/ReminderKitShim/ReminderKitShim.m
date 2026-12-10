#import "ReminderKitShim.h"
#import <objc/message.h>
#import <EventKit/EventKit.h>
#include <errno.h>

NSErrorDomain const RNErrorDomain = @"ReminderCLI.Native";
static NSString * const RNFailureName = @"RNFailure";

__attribute__((noreturn)) static void Refuse(RNErrorCode code, NSString *message) {
    @throw [NSException exceptionWithName:RNFailureName reason:message userInfo:@{@"code": @(code)}];
}
static id Required(id value, NSString *operation) {
    if (!value) Refuse(RNErrorBackend, [operation stringByAppendingString:@" returned no value"]);
    return value;
}
id RNGuard(id (^body)(void), NSError **error) {
    if (error) *error = nil;
    @try { return Required(body(), @"Native operation"); }
    @catch (NSException *exception) {
        RNErrorCode code = [exception.name isEqual:RNFailureName]
            ? [exception.userInfo[@"code"] integerValue] : RNErrorUnsupported;
        if (error) *error = [NSError errorWithDomain:RNErrorDomain code:code userInfo:@{
            NSLocalizedDescriptionKey: exception.reason ?: exception.name,
            @"exception": exception.name,
            @"affectedIDs": exception.userInfo[@"affectedIDs"] ?: @[]
        }];
        return nil;
    }
}

NSInteger RNAuthorizationStatus(void) {
    @try { return [EKEventStore authorizationStatusForEntityType:EKEntityTypeReminder]; }
    @catch (__unused NSException *exception) { return -1; }
}
BOOL RNRequestAuthorization(NSTimeInterval timeout, NSError **error) {
    NSNumber *granted = RNGuard(^id {
        EKEventStore *store = [EKEventStore new];
        dispatch_semaphore_t finished = dispatch_semaphore_create(0);
        __block BOOL allowed = NO;
        __block NSError *authorizationError = nil;
        [store requestFullAccessToRemindersWithCompletion:^(BOOL success, NSError *failure) {
            allowed = success; authorizationError = failure; dispatch_semaphore_signal(finished);
        }];
        if (dispatch_semaphore_wait(finished, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(timeout * NSEC_PER_SEC))) != 0)
            Refuse(RNErrorPermission, @"macOS is showing a Reminders access dialog for RemindersBridge. Ask the user to click Allow, then retry this command.");
        if (authorizationError) Refuse(RNErrorPermission, authorizationError.localizedDescription);
        return @(allowed);
    }, error);
    return granted.boolValue;
}

// ABI-specific sends. A void return must never be passed through an object-return
// function pointer under ARC. Scalars are NSInteger/NSUInteger, BOOL or double.
static SEL Selector(const char *name) { return sel_registerName(name); }
// Generate the otherwise identical send fences, retaining an explicit C signature
// for every wrapper. In particular void sends never go through an id-returning cast.
#define RN_SEND(Name, Result, Parameters, Signature, Arguments) \
    static Result Name Parameters { \
        Required(target, [NSString stringWithUTF8String:name]); \
        return ((Result (*) Signature)objc_msgSend) Arguments; \
    }
RN_SEND(O, id, (id target, const char *name), (id, SEL), (target, Selector(name)))
RN_SEND(O1, id, (id target, const char *name, id a), (id, SEL, id), (target, Selector(name), a))
RN_SEND(O2, id, (id target, const char *name, id a, id b), (id, SEL, id, id), (target, Selector(name), a, b))
RN_SEND(O3, id, (id target, const char *name, id a, id b, id c), (id, SEL, id, id, id), (target, Selector(name), a, b, c))
RN_SEND(V, void, (id target, const char *name), (id, SEL), (target, Selector(name)))
RN_SEND(V1, void, (id target, const char *name, id a), (id, SEL, id), (target, Selector(name), a))
RN_SEND(V2, void, (id target, const char *name, id a, id b), (id, SEL, id, id), (target, Selector(name), a, b))
RN_SEND(I, NSInteger, (id target, const char *name), (id, SEL), (target, Selector(name)))
RN_SEND(B, BOOL, (id target, const char *name), (id, SEL), (target, Selector(name)))
RN_SEND(D, double, (id target, const char *name), (id, SEL), (target, Selector(name)))
RN_SEND(SI, void, (id target, const char *name, NSInteger value), (id, SEL, NSInteger), (target, Selector(name), value))
RN_SEND(SB, void, (id target, const char *name, BOOL value), (id, SEL, BOOL), (target, Selector(name), value))
RN_SEND(SD, void, (id target, const char *name, double value), (id, SEL, double), (target, Selector(name), value))
#undef RN_SEND
static Class C(NSString *name) {
    Class cls = NSClassFromString(name);
    if (!cls) Refuse(RNErrorUnsupported, [@"Missing native class " stringByAppendingString:name]);
    return cls;
}
static id NativeResult(id result, NSError *error, NSString *operation) {
    if (error) Refuse(RNErrorBackend, [NSString stringWithFormat:@"%@: %@ (%@/%ld)", operation,
        error.localizedDescription, error.domain, (long)error.code]);
    return Required(result, operation);
}
// Keep each NSError** send's ABI explicit. Only ordinary object results use
// this fence; section misses and ambiguous saves have different error contracts.
#define RN_FETCH(Name, Signature, Parameters, Diagnostic, ...) \
    static id Name Parameters { \
        NSError *error = nil; \
        id result = ((id (*) Signature)objc_msgSend)(Required(target, @"Fetch receiver"), Selector(name), ##__VA_ARGS__, &error); \
        return NativeResult(result, error, Diagnostic); \
    }
RN_FETCH(Fetch, (id, SEL, NSError **), (id target, const char *name), @(name))
RN_FETCH(Fetch1, (id, SEL, id, NSError **), (id target, const char *name, id a), @(name), a)
RN_FETCH(FetchReminderBatch, (id, SEL, id, id, NSError **), (id target, const char *name, id ids, id options), @"Fetch reminders by ID", ids, options)
RN_FETCH(Fetch3, (id, SEL, id, id, id, NSError **), (id target, const char *name, NSString *operation, id a, id b, id c), operation, a, b, c)
RN_FETCH(FetchListRows, (id, SEL, id, BOOL, BOOL, NSError **), (id target, const char *name, id listID), @"Fetch list including completed reminders and subtasks", listID, YES, YES)
RN_FETCH(AttachImage, (id, SEL, id, NSUInteger, NSUInteger, NSError **), (id target, const char *name, id url, NSUInteger width, NSUInteger height), @"Attach staged image", url, width, height)
#undef RN_FETCH
static NSString *ID(id objectID) {
    return objectID ? Required([O(objectID, "uuid") UUIDString], @"Object identifier") : nil;
}
static NSString *ObjectID(id object) { return ID(O(object, "objectID")); }
static NSArray *Map(NSArray *objects, id (^project)(id)) {
    NSMutableArray *values = [NSMutableArray array];
    for (id object in objects) [values addObject:project(object)];
    return values;
}
static NSArray *ObjectIDs(NSArray *objects, NSString *operation) {
    return Map(objects, ^id(id object) { return Required(ObjectID(object), operation); });
}
static id OptionalObject(id target, const char *name) {
    return target ? O(target, name) : nil;
}
static void Put(NSMutableDictionary *dictionary, NSString *key, id value) {
    if (value) dictionary[key] = value;
}
static void MergeUniqueStrings(NSMutableArray *target, id values) {
    for (id value in values ?: @[]) if (![target containsObject:value]) [target addObject:value];
}
static id Nullable(id value) { return value == NSNull.null ? nil : value; }
static id CacheValue(NSMutableDictionary *cache, id key, id value) {
    cache[key] = value ?: NSNull.null;
    return value;
}
static BOOL SameID(NSString *a, NSString *b) { return a && b && [a caseInsensitiveCompare:b] == NSOrderedSame; }
static BOOL SameOptional(NSString *a, NSString *b) { return (a == nil && b == nil) || SameID(a, b); }
static NSUUID *ParseUUID(id value) {
    return [value isKindOfClass:NSString.class] ? [[NSUUID alloc] initWithUUIDString:value] : nil;
}
static id DictionaryValue(id value, NSString *key) {
    return [value isKindOfClass:NSDictionary.class] ? value[key] : nil;
}
static NSArray *UUIDRows(id rows, NSString *container, NSString *key) {
    if (![rows isKindOfClass:NSArray.class])
        Refuse(RNErrorBackend, container ? @"Native smart-list response has no reminder rows" : @"Native query returned invalid ID rows");
    return Map(rows, ^id(id row) {
        NSString *uuid = DictionaryValue(container ? DictionaryValue(row, container) : row, key);
        if (!ParseUUID(uuid)) Refuse(RNErrorBackend, container ? @"Malformed native smart-list row" : @"Malformed native query ID");
        return uuid.uppercaseString;
    });
}
static NSArray *UUIDs(id rows, NSString *key) {
    return [NSOrderedSet orderedSetWithArray:UUIDRows(rows, nil, key)].array;
}
static id Color(NSDictionary *spec) {
    if (!spec) return nil;
    if (!spec[@"name"]) return Required(O1(C(@"REMColor"), "colorWithHexString:", spec[@"hex"]), @"Color");
    return Required(O2([C(@"REMColor") alloc], "initWithCKSymbolicColorName:hexString:", spec[@"name"], spec[@"hex"]), @"Color");
}
static id Badge(NSString *value) {
    if (!value.length) return nil;
    const char *initializer = [value canBeConvertedToEncoding:NSASCIIStringEncoding] ? "initWithEmblem:" : "initWithEmoji:";
    return Required(O1([C(@"REMListBadge") alloc], initializer, value), @"List badge");
}
static NSDictionary *ColorValue(id value) {
    if (!value) return nil;
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    Put(out, @"name", O(value, "ckSymbolicColorName"));
    Put(out, @"hex", O(value, "hexString"));
    return out;
}

@implementation RNBridge {
    id _store;
    id _sectionView;
    BOOL _saveAttempted;
    NSMutableDictionary *_activeCache;
    NSMutableDictionary *_concealedCache;
    NSMutableDictionary *_sectionCache;
    NSMutableDictionary *_positionsCache;
    NSMutableSet *_sectionlessLists;
    NSArray *_listsCache;
    NSArray<NSString *> *_lastSavedReminderIDs;
    NSArray<NSString *> *_lastIntroducedReminderIDs;
}
+ (instancetype)openWithError:(NSError **)error {
    return RNGuard(^id {
        NSError *loadError = nil;
        NSBundle *bundle = [NSBundle bundleWithPath:@"/System/Library/PrivateFrameworks/ReminderKit.framework"];
        if (![bundle loadAndReturnError:&loadError]) Refuse(RNErrorUnsupported, loadError.localizedDescription ?: @"ReminderKit unavailable");
        RNBridge *bridge = [RNBridge new];
        bridge->_store = Required(((id (*)(id, SEL, BOOL))objc_msgSend)([C(@"REMStore") alloc], Selector("initUserInteractive:"), YES), @"Open store");
        bridge->_sectionView = Required(O1([C(@"REMListSectionsDataView") alloc], "initWithStore:", bridge->_store), @"Sections view");
        C(@"REMSaveRequest");
        return bridge;
    }, error);
}
- (id)guard:(id (^)(void))body error:(NSError **)error {
    _saveAttempted = NO;
    _lastSavedReminderIDs = @[];
    _lastIntroducedReminderIDs = @[];
    _activeCache = [NSMutableDictionary dictionary];
    _concealedCache = [NSMutableDictionary dictionary];
    _sectionCache = [NSMutableDictionary dictionary];
    _positionsCache = [NSMutableDictionary dictionary];
    _sectionlessLists = [NSMutableSet set];
    _listsCache = nil;
    id result = RNGuard(^id {
        @try { return body(); }
        @catch (NSException *exception) {
            if (self->_saveAttempted) @throw [NSException exceptionWithName:RNFailureName
                reason:[@"Native save may have changed data: " stringByAppendingString:exception.reason ?: exception.name]
                userInfo:@{@"code": @(RNErrorOutcomeUnknown), @"affectedIDs": self->_lastSavedReminderIDs ?: @[]}];
            @throw;
        }
    }, error);
    _activeCache = nil; _concealedCache = nil; _sectionCache = nil; _positionsCache = nil;
    _sectionlessLists = nil; _listsCache = nil;
    return result;
}
- (BOOL)guardBool:(void (^)(void))body error:(NSError **)error {
    return [self guard:^id {
        body();
        return @YES;
    } error:error] != nil;
}
// Shared guarded save edges. Lookups and change construction stay inside the fence;
// commit still owns the may-have-mutated marker and request-owned identity receipts.
- (NSString *)creating:(id (^)(id request))body error:(NSError **)error {
    return [self guard:^id {
        id request = [self request];
        NSString *identifier = Required(ObjectID(body(request)), @"Created object ID");
        [self commit:request]; return identifier;
    } error:error];
}
- (BOOL)updating:(id (^)(void))lookup selector:(const char *)selector apply:(void (^)(id object, id change, id request))body error:(NSError **)error {
    return [self guardBool:^{
        id request = [self request], object = lookup();
        body(object, Required(O1(request, selector, object), @"Native change item"), request);
        [self commit:request];
    } error:error];
}
- (BOOL)remove:(id (^)(void))lookup updating:(const char *)update selector:(const char *)remove error:(NSError **)error {
    return [self updating:lookup selector:update apply:^(id object, id change, id request) {
        V(change, remove);
    } error:error];
}
- (id)request { return Required(O1([C(@"REMSaveRequest") alloc], "initWithStore:", _store), @"Save request"); }
- (NSArray<NSString *> *)lastSavedReminderIDs { return _lastSavedReminderIDs ?: @[]; }
- (NSArray<NSString *> *)lastIntroducedReminderIDs { return _lastIntroducedReminderIDs ?: @[]; }
- (NSArray<NSString *> *)trackedReminderIDs:(id)request {
    NSDictionary *changes = Required(O(request, "trackedReminderChangeItems"), @"Native tracked reminder changes");
    if (![changes isKindOfClass:NSDictionary.class]) Refuse(RNErrorBackend, @"Tracked native reminder changes are not a dictionary");
    NSMutableSet *identifiers = [NSMutableSet set];
    for (id container in changes.allValues) {
        if (![container isKindOfClass:C(@"REMSaveRequestTrackedValueContainer")])
            Refuse(RNErrorBackend, @"Tracked native reminder value is not a container");
        // Dictionary values wrap weak/template change items; do not copy or ask
        // the container itself for objectID when capturing this request's receipt.
        id change = Required(O(container, "valueWithoutPerformingCopy"), @"Tracked reminder change item");
        [identifiers addObject:Required(ObjectID(change), @"Tracked reminder ID")];
    }
    return [identifiers.allObjects sortedArrayUsingSelector:@selector(compare:)];
}
- (void)commit:(id)request {
    _lastSavedReminderIDs = [self trackedReminderIDs:request];
    _saveAttempted = YES; // Includes throws and false-without-error, not just NSError.
    NSError *error = nil;
    BOOL saved = ((BOOL (*)(id, SEL, NSError **))objc_msgSend)(Required(request, @"Save request"), Selector("saveSynchronouslyWithError:"), &error);
    if (!saved || error) Refuse(RNErrorOutcomeUnknown, error.localizedDescription ?: @"Native save did not confirm acceptance");
    NSMutableSet *after = [NSMutableSet setWithArray:[self trackedReminderIDs:request]];
    NSMutableSet *introduced = [after mutableCopy];
    [introduced minusSet:[NSSet setWithArray:_lastSavedReminderIDs]];
    _lastIntroducedReminderIDs = [introduced.allObjects sortedArrayUsingSelector:@selector(compare:)];
    [after addObjectsFromArray:_lastSavedReminderIDs];
    _lastSavedReminderIDs = [after.allObjects sortedArrayUsingSelector:@selector(compare:)];
}
- (NSArray *)rawLists {
    return _listsCache ?: (_listsCache = Fetch(_store, "fetchEligibleDefaultListsWithError:"));
}
- (NSArray *)rawGroups {
    NSMutableArray *values = [NSMutableArray array];
    ((void (*)(id, SEL, void (^)(id, BOOL *)))objc_msgSend)(_store, Selector("enumerateAllGroupsAndListsWithBlock:"), ^(id item, BOOL *stop) {
        if (B(item, "isGroup")) [values addObject:item];
    });
    return values;
}
- (id)find:(NSString *)identifier in:(NSArray *)objects {
    if (!ParseUUID(identifier)) Refuse(RNErrorInvalidInput, @"Native identifiers must be UUIDs");
    for (id object in objects) if (SameID(ObjectID(object), identifier)) return object;
    Refuse(RNErrorNotFound, [@"Object not found: " stringByAppendingString:identifier]);
}
- (id)list:(NSString *)identifier { return [self find:identifier in:[self rawLists]]; }
- (id)group:(NSString *)identifier { return [self find:identifier in:[self rawGroups]]; }
- (NSArray *)targetLists:(NSString *)identifier {
    NSArray *lists = identifier ? @[[self list:identifier]] : [self rawLists];
    return [lists filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(id list, NSDictionary *bindings) {
        return !B(list, "isGroup");
    }]];
}
- (id)account { return Required(O(Fetch(_store, "fetchDefaultListWithError:"), "account"), @"Default account"); }
- (id)reminderObjectID:(NSString *)identifier {
    NSUUID *uuid = ParseUUID(identifier);
    if (!uuid) Refuse(RNErrorInvalidInput, @"Invalid reminder UUID");
    return Required(O1(C(@"REMReminder"), "objectIDWithUUID:", uuid), @"Reminder object ID");
}
- (void)cacheReminders:(NSArray<NSString *> *)identifiers concealed:(BOOL)concealed {
    NSMutableDictionary *cache = concealed ? _concealedCache : _activeCache;
    NSMutableArray *objectIDs = [NSMutableArray array], *missing = [NSMutableArray array];
    for (NSString *identifier in identifiers) if (!cache[identifier.uppercaseString]) {
        [missing addObject:identifier.uppercaseString];
        [objectIDs addObject:[self reminderObjectID:identifier]];
    }
    if (!missing.count) return;
    id options = O(C(@"REMReminderFetchOptions"), concealed ? "fetchOptionsIncludingConcealed" : "fetchOptionsIncludingDueDateDeltaAlerts");
    NSDictionary *values = FetchReminderBatch(_store, "fetchRemindersWithObjectIDs:fetchOptions:error:", objectIDs, Required(options, @"Fetch options"));
    for (NSUInteger index = 0; index < missing.count; index++) {
        id value = values[objectIDs[index]];
        if (value && !SameID(ObjectID(value), missing[index])) Refuse(RNErrorBackend, @"Reminder identity mismatch");
        CacheValue(cache, missing[index], value);
    }
}
- (id)rawReminder:(NSString *)identifier concealed:(BOOL)concealed {
    [self cacheReminders:@[identifier] concealed:concealed];
    return Nullable((concealed ? _concealedCache : _activeCache)[identifier.uppercaseString]);
}
- (BOOL)isConcealed:(id)object {
    if (!O(object, "listID")) return YES;
    id parentID = O(object, "parentReminderID");
    if (!parentID) return NO;
    id parent = [self rawReminder:ID(parentID) concealed:YES];
    if (!parent) Refuse(RNErrorBackend, @"Reminder has an unavailable parent; deletion state cannot be determined");
    return O(parent, "listID") == nil;
}
- (id)existingReminder:(NSString *)identifier {
    id object = [self rawReminder:identifier concealed:NO];
    if (!object || [self isConcealed:object]) Refuse(RNErrorNotFound, @"Active reminder not found");
    return object;
}
- (NSArray *)rawReminders:(id)list {
    id view = Required(O1([C(@"REMRemindersDataView") alloc], "initWithStore:", _store), @"Reminders view");
    return FetchListRows(view, "fetchRemindersWithListID:includingSubtasks:includingCompleted:error:", O(list, "objectID"));
}
- (NSArray *)rawSections:(id)list { return Fetch1(_store, "fetchListSectionsWithListObjectID:error:", O(list, "objectID")); }
- (id)section:(NSString *)identifier list:(id)list { return [self find:identifier in:[self rawSections:list]]; }
- (NSArray *)rawSmartLists { return Fetch(_store, "fetchCustomSmartListsWithError:"); }
- (NSArray *)rawTemplates {
    id view = Required(O1([C(@"REMTemplatesDataView") alloc], "initWithStore:", _store), @"Templates view");
    return Fetch1(view, "fetchTemplatesInAccount:error:", [self account]);
}
- (NSArray *)sectionValues:(id)list {
    NSMutableArray *result = [NSMutableArray array];
    NSArray *sections = [self rawSections:list];
    for (NSUInteger index = 0; index < sections.count; index++) {
        id section = sections[index];
        NSMutableDictionary *value = [@{@"id": Required(ObjectID(section), @"Section ID"),
            @"name": Required(O(section, "displayName"), @"Section name"), @"listID": ObjectID(list)} mutableCopy];
        NSUInteger neighbor = index > 0 ? index - 1 : 1;
        if (neighbor < sections.count) value[@"position"] = @{@"id": ObjectID(sections[neighbor]), @"after": @(index > 0)};
        [result addObject:value];
    }
    return result;
}
- (NSArray *)sharees:(id)list {
    id context = O(list, "shareeContext");
    if (!context) return @[]; // An unshared list legitimately has no sharee context.
    return Map(Required(O(context, "sharees"), @"Shared-list members"), ^id(id sharee) {
        NSString *name = O(sharee, "formattedName") ?: O(sharee, "displayName") ?: O(sharee, "address") ?: @"";
        NSString *me = O(O(list, "storage"), "currentUserShareParticipantID");
        NSString *identifier = ObjectID(sharee);
        return @{@"id": identifier, @"name": name, @"status": @(I(sharee, "status")), @"me": @(SameID(identifier, me))};
    });
}
- (NSDictionary *)listValue:(id)list {
    NSMutableDictionary *result = [@{
        @"id": ObjectID(list), @"name": Required(O(O(list, "storage"), "name"), @"List name"),
        @"pinned": @(B(list, "isPinned")),
        @"groceries": @(B(O(list, "storage"), "shouldCategorizeGroceryItems")),
        @"members": [self sharees:list]
    } mutableCopy];
    Put(result, @"groupID", ID(OptionalObject(O(list, "parentList"), "objectID")));
    Put(result, @"color", ColorValue(O(list, "color")));
    Put(result, @"icon", O(list, "badgeEmblem"));
    Put(result, @"sorting", O(O(list, "storage"), "sortingStyle"));
    return result;
}
- (NSArray *)guardedRows:(NSArray *(^)(void))fetch project:(id (^)(id))project error:(NSError **)error {
    return [self guard:^id { return Map(fetch(), project); } error:error];
}
- (NSArray *)listsWithError:(NSError **)error {
    return [self guardedRows:^NSArray *{ return [self targetLists:nil]; }
        project:^id(id list) { return [self listValue:list]; } error:error];
}
- (NSArray *)sectionsInList:(NSString *)listID error:(NSError **)error {
    return [self guard:^id {
        NSMutableArray *result = [NSMutableArray array];
        for (id list in [self targetLists:listID]) [result addObjectsFromArray:[self sectionValues:list]];
        return result;
    } error:error];
}
- (NSArray *)groupsWithError:(NSError **)error {
    return [self guardedRows:^NSArray *{ return [self rawGroups]; } project:^id(id group) {
        return @{@"id": ObjectID(group), @"name": Required(O(O(group, "storage"), "name"), @"Group name")};
    } error:error];
}
- (id)invoke:(NSString *)className parameters:(NSDictionary *)parameters storages:(NSDictionary *)storages {
    if (![[NSBundle bundleWithPath:@"/System/Library/PrivateFrameworks/ReminderKitInternal.framework"] load])
        Refuse(RNErrorUnsupported, @"Native query evaluator unavailable");
    NSError *failure = nil;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:parameters format:NSPropertyListBinaryFormat_v1_0 options:0 error:&failure];
    NativeResult(data, failure, @"Encode native query");
    id invocation = Required(O1([C(className) alloc], "initWithFetchResultTokenToDiffAgainst:", nil), @"Native invocation");
    id reply = Fetch3(_store, "resultFromPerformingSwiftInvocation:parametersData:storages:error:", @"Native query", invocation, data, storages);
    id result = [NSPropertyListSerialization propertyListWithData:Required(O(reply, "resultData"), @"Query result") options:0 format:nil error:&failure];
    return NativeResult(result, failure, @"Decode native query");
}
- (NSArray *)reminderIDsWithIncludedTags:(NSArray<NSString *> *)include excludedTags:(NSArray<NSString *> *)exclude matchAll:(BOOL)matchAll error:(NSError **)error {
    return RNGuard(^id {
        return UUIDs([self invoke:@"REMHashtagLabelDataView_ReminderIDsIncludeExcludeOperationInvocation"
            parameters:@{@"include": include, @"exclude": exclude, @"operation": @{matchAll ? @"all" : @"any": @{}}} storages:@{}], @"uuid");
    }, error);
}
- (NSArray *)reminderIDsForTag:(NSString *)name {
    NSError *error = nil;
    id result = [self reminderIDsWithIncludedTags:@[name] excludedTags:@[] matchAll:YES error:&error];
    return NativeResult(result, error, @"Select tag reminders");
}
- (NSSet *)hashtagIDsForNames:(NSArray<NSString *> *)names {
    id rows = [self invoke:@"REMHashtagLabelDataView_HashtagIDsWithHashtagLabelNamesInvocation"
        parameters:@{@"hashtagLabelNamesToSearch": names} storages:@{}];
    return [NSSet setWithArray:UUIDs(rows, @"uuid")];
}
- (BOOL)validateTag:(NSString *)name error:(NSError **)error {
    return [self guardBool:^{
        if (![self hashtagIDsForNames:@[name]].count) Refuse(RNErrorNotFound, @"Native tag not found");
    } error:error];
}
- (NSArray *)tagCountsWithError:(NSError **)error {
    return [self guard:^id {
        id labels = [self invoke:@"REMHashtagLabelDataView_AllHashtagLabelsInvocation" parameters:@{} storages:@{}];
        if (![labels isKindOfClass:NSArray.class]) Refuse(RNErrorBackend, @"Invalid native tag catalog");
        NSMutableDictionary *selection = [NSMutableDictionary dictionary];
        NSMutableSet *allIDs = [NSMutableSet set];
        for (id label in labels) {
            NSString *name = DictionaryValue(label, @"name");
            if (![name isKindOfClass:NSString.class]) Refuse(RNErrorBackend, @"Malformed native tag label");
            NSArray *ids = [self reminderIDsForTag:name];
            selection[name] = ids; [allIDs addObjectsFromArray:ids];
        }
        [self cacheReminders:allIDs.allObjects concealed:NO];
        return Map([selection.allKeys sortedArrayUsingSelector:@selector(compare:)], ^id(NSString *name) {
            NSUInteger open = 0;
            for (NSString *identifier in selection[name]) if (!B([self existingReminder:identifier], "isCompleted")) open++;
            return @{@"name": name, @"openCount": @(open), @"totalCount": @([selection[name] count])};
        });
    } error:error];
}
- (BOOL)validateRecoveryForList:(NSString *)listID error:(NSError **)error {
    return [self guardBool:^{
        id account = Required(O([self list:listID], "account"), @"Recovery account");
        if (!B(O(account, "capabilities"), "supportsRecentlyDeletedList")) Refuse(RNErrorUnsupported, @"Target account does not support Recently Deleted");
    } error:error];
}
- (BOOL)validateSmartListCreationWithError:(NSError **)error {
    return [self guardBool:^{
        if (!B(O([self account], "capabilities"), "supportsCustomSmartLists")) Refuse(RNErrorUnsupported, @"Default account does not support custom smart lists");
    } error:error];
}
- (NSString *)defaultListWithError:(NSError **)error {
    return [self guard:^id { return ObjectID(Fetch(self->_store, "fetchDefaultListWithError:")); } error:error];
}

static NSDictionary *RuleValue(id rule) {
    NSMutableDictionary *value = [@{@"frequency": @(I(rule, "frequency")), @"interval": @(I(rule, "interval"))} mutableCopy];
    NSMutableArray *days = [NSMutableArray array];
    for (id day in O(rule, "daysOfTheWeek") ?: @[]) [days addObject:@[@(I(day, "dayOfTheWeek")), @(I(day, "weekNumber"))]];
    value[@"weekdays"] = days;
    for (NSString *key in @[@"daysOfTheMonth", @"monthsOfTheYear", @"weeksOfTheYear", @"daysOfTheYear", @"setPositions"])
        Put(value, key, O(rule, key.UTF8String));
    id end = O(rule, "recurrenceEnd");
    if (end) {
        if (B(end, "usesEndDate")) Put(value, @"endDate", O(end, "endDate"));
        else value[@"count"] = @(I(end, "occurrenceCount"));
    }
    return value;
}
static NSDictionary *PlaceValue(id trigger) {
    if ([trigger isKindOfClass:C(@"REMAlarmVehicleTrigger")]) return @{@"vehicle": @(I(trigger, "event"))};
    if (![trigger isKindOfClass:C(@"REMAlarmLocationTrigger")]) return nil;
    id place = Required(O(trigger, "structuredLocation"), @"Location alarm place");
    NSMutableDictionary *value = [@{@"proximity": @(I(trigger, "proximity")), @"title": O(place, "title") ?: @"",
        @"latitude": @(D(place, "latitude")), @"longitude": @(D(place, "longitude")), @"radius": @(D(place, "radius"))} mutableCopy];
    Put(value, @"address", O(place, "address"));
    return value;
}
- (NSString *)sectionIDForReminder:(id)reminder {
    NSString *identifier = ObjectID(reminder);
    id cached = _sectionCache[identifier];
    if (cached) return Nullable(cached);
    if ([_sectionlessLists containsObject:ID(O(reminder, "listID"))]) return nil;
    NSError *error = nil;
    id section = ((id (*)(id, SEL, id, NSError **))objc_msgSend)(_sectionView, Selector("fetchListSectionWithReminderID:error:"), O(reminder, "objectID"), &error);
    // ReminderKit reports an ordinary unsectioned reminder as this error.
    if (error && (section || ![error.domain isEqualToString:@"com.apple.reminderkit"] || error.code != -3009))
        Refuse(RNErrorBackend, error.localizedDescription);
    return CacheValue(_sectionCache, identifier, section ? ObjectID(section) : nil);
}
- (NSDictionary *)positionForReminder:(id)reminder {
    NSString *listID = ID(O(reminder, "listID")), *current = ObjectID(reminder);
    NSMutableDictionary *state = _positionsCache[listID];
    if (!state) {
        id order = Required(O([self list:listID], "reminderIDsOrdering"), @"Native reminder manual order");
        NSArray *objects = [order isKindOfClass:NSOrderedSet.class] ? [order array] : order;
        if (![objects isKindOfClass:NSArray.class]) Refuse(RNErrorBackend, @"Invalid reminder manual ordering representation");
        NSMutableArray *identifiers = [NSMutableArray array];
        NSMutableDictionary *indexes = [NSMutableDictionary dictionary];
        for (id objectID in objects) {
            NSString *identifier = Required(ID(objectID), @"Ordered reminder ID");
            if (!indexes[identifier]) { indexes[identifier] = @(identifiers.count); [identifiers addObject:identifier]; }
        }
        state = [@{@"ids": identifiers, @"indexes": indexes, @"cursor": @0,
                   @"last": [NSMutableDictionary dictionary], @"positions": [NSMutableDictionary dictionary]} mutableCopy];
        _positionsCache[listID] = state;
    }
    NSNumber *target = state[@"indexes"][current];
    if (!target) return nil; // No manual-order record: do not manufacture a neighbor.
    NSArray *identifiers = state[@"ids"];
    NSMutableDictionary *last = state[@"last"], *positions = state[@"positions"];
    NSUInteger cursor = [state[@"cursor"] unsignedIntegerValue];
    // Scan each ordering entry at most once per read. A first sibling needs
    // lookahead only until its next sibling (or the end), not the whole list.
    while (cursor < identifiers.count && (cursor <= target.unsignedIntegerValue || !positions[current])) {
        NSString *identifier = identifiers[cursor++];
        state[@"cursor"] = @(cursor);
        id candidate = SameID(identifier, current) ? reminder : [self rawReminder:identifier concealed:NO];
        if (!candidate || [self isConcealed:candidate]) continue;
        NSArray *key = @[(ID(O(candidate, "parentReminderID")) ?: @"").uppercaseString,
                         ([self sectionIDForReminder:candidate] ?: @"").uppercaseString];
        NSString *previous = last[key];
        if (previous) {
            positions[identifier] = @{@"id": previous, @"after": @YES};
            if (!positions[previous]) positions[previous] = @{@"id": identifier, @"after": @NO};
        }
        last[key] = identifier;
    }
    return positions[current];
}
static void RefuseImageRead(NSURL *url, NSError *error) {
    NSError *posixError = [error.domain isEqualToString:NSPOSIXErrorDomain] ? error : error.userInfo[NSUnderlyingErrorKey];
    NSInteger posix = [posixError isKindOfClass:NSError.class] && [posixError.domain isEqualToString:NSPOSIXErrorDomain] ? posixError.code : 0;
    NSInteger cocoa = [error.domain isEqualToString:NSCocoaErrorDomain] ? error.code : 0;
    NSString *diag = [NSString stringWithFormat:@"%@/%ld%@", error.domain ?: @"unknown", (long)error.code,
        posix ? [NSString stringWithFormat:@", errno=%ld", (long)posix] : @""];
    if (cocoa == NSFileReadNoPermissionError || posix == EPERM || posix == EACCES) {
        NSString *bundlePath = NSBundle.mainBundle.bundlePath;
        NSString *target = [bundlePath.pathExtension isEqualToString:@"app"] ? bundlePath : (NSProcessInfo.processInfo.arguments.firstObject ?: bundlePath);
        Refuse(RNErrorPermission, [NSString stringWithFormat:
            @"Explicit image byte read denied by macOS Full Disk Access on the Reminders group container (%@). "
            "Because the worker disclaims caller TCC responsibility, Reminders access and Terminal Full Disk Access do not grant read access here. "
            "Grant Full Disk Access to %@ in System Settings > Privacy & Security > Full Disk Access "
            "(run: open \"x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles\"), then retry.", diag, target]);
    }
    if (cocoa == NSFileReadNoSuchFileError || posix == ENOENT)
        Refuse(RNErrorNotFound, [NSString stringWithFormat:@"Image attachment file '%@' is not present on local disk (%@); "
            "it may not be downloaded from iCloud yet. Open Reminders to download the attachment, then retry.", url.lastPathComponent ?: @"attachment", diag]);
    NativeResult(nil, error, @"Read native image attachment");
}
- (NSData *)readImageAtURL:(NSURL *)url error:(NSError **)error {
    return [NSData dataWithContentsOfURL:url options:0 error:error];
}
// A pre-existing iCloud attachment can lack a local file URL. Metadata reads must
// stay non-fatal, so synthesize a deterministic name without a sourceURL.
static NSString *FallbackImageName(NSString *identifier, NSString *uti) {
    NSString *suffix = @{@"public.png": @".png", @"public.jpeg": @".jpg", @"public.gif": @".gif",
        @"org.webmproject.webp": @".webp", @"public.heic": @".heic", @"public.heif": @".heif",
        @"public.tiff": @".tiff", @"com.microsoft.bmp": @".bmp"}[uti] ?: @"";
    return [identifier stringByAppendingString:suffix];
}
- (NSDictionary *)reminderValue:(id)reminder concealed:(BOOL)concealed {
    NSMutableDictionary *result = [@{@"id": ObjectID(reminder), @"title": Required(O(reminder, "titleAsString"), @"Reminder title"),
        @"completed": @(B(reminder, "isCompleted")), @"flagged": @(I(reminder, "flagged")), @"priority": @(I(reminder, "priority"))} mutableCopy];
    Put(result, @"listID", ID(O(reminder, "listID")));
    Put(result, @"parentID", ID(O(reminder, "parentReminderID")));
    id subtaskContext = O(reminder, "subtaskContext");
    // A subtask has no subtask context. A top-level object's child fetch must
    // succeed; failure is never confused with an empty child collection.
    NSArray *children = !subtaskContext ? @[] : concealed
        ? Fetch1(subtaskContext, "fetchRemindersWithFetchOptions:error:", O(C(@"REMReminderFetchOptions"), "fetchOptionsIncludingConcealed"))
        : Fetch(subtaskContext, "fetchRemindersWithError:");
    result[@"childIDs"] = ObjectIDs(children, @"Child reminder ID");
    if (concealed) return result;
    for (NSString *key in @[@"notesAsString", @"dueDateComponents", @"startDateComponents", @"completionDate", @"creationDate", @"lastModifiedDate"])
        Put(result, key, O(reminder, key.UTF8String));
    result[@"urgent"] = @(B(reminder, "isUrgentStateEnabledForCurrentUser"));
    NSArray *tags = Map(O(reminder, "hashtags"), ^id(id tag) { return Required(O(tag, "name"), @"Tag name"); });
    result[@"tags"] = [tags sortedArrayUsingSelector:@selector(compare:)];
    NSArray *rules = O(reminder, "recurrenceRules") ?: @[];
    if (rules.count > 1) Refuse(RNErrorUnsupported, @"Multiple native recurrence rules cannot be represented without loss");
    if (rules.count) result[@"repeat"] = RuleValue(rules.firstObject);
    NSMutableArray *phones = [NSMutableArray array], *emails = [NSMutableArray array];
    id contact = O(reminder, "contactHandles");
    if (contact) { MergeUniqueStrings(phones, O(contact, "phones")); MergeUniqueStrings(emails, O(contact, "emails")); }
    for (id alarm in O(reminder, "alarms") ?: @[]) {
        if (B(alarm, "isSnooze")) continue;
        id trigger = Required(O(alarm, "trigger"), @"Alarm trigger");
        NSDictionary *place = PlaceValue(trigger);
        if (place) {
            if (result[@"location"]) Refuse(RNErrorUnsupported, @"Multiple location/vehicle alarms cannot be represented without loss");
            result[@"location"] = place;
        } else if ([trigger isKindOfClass:C(@"REMAlarmContactTrigger")]) {
            id rep = Required(O(trigger, "contactRepresentation"), @"Contact alarm representation");
            MergeUniqueStrings(phones, O(rep, "phones"));
            MergeUniqueStrings(emails, O(rep, "emails"));
        } else if ([trigger isKindOfClass:C(@"REMAlarmDateTrigger")]) Required(O(trigger, "dateComponents"), @"Date alarm");
        else Refuse(RNErrorUnsupported, [@"Unrepresentable alarm type " stringByAppendingString:NSStringFromClass([trigger class])]);
    }
    if (phones.count || emails.count) result[@"contact"] = @{@"phones": phones, @"emails": emails};
    id attachments = O(reminder, "attachmentContext");
    result[@"urls"] = Map(OptionalObject(attachments, "urlAttachments"), ^id(id attachment) {
        return Required([O(attachment, "url") absoluteString], @"URL attachment");
    });
    result[@"images"] = Map(OptionalObject(attachments, "imageAttachments"), ^id(id image) {
        NSURL *url = O(image, "fileURL");
        NSString *uti = Required(O(image, "uti"), @"Image content type");
        NSString *fileName = url.lastPathComponent ?: FallbackImageName(ObjectID(image), uti);
        NSMutableDictionary *info = [@{@"id": ObjectID(image), @"type": uti,
            @"size": @(I(image, "fileSize")), @"fileName": fileName} mutableCopy];
        if (url) info[@"sourceURL"] = url;
        return info;
    });
    id assignment = OptionalObject(O(reminder, "assignmentContext"), "currentAssignment");
    Put(result, @"assigneeID", ID(OptionalObject(assignment, "assigneeID")));
    result[@"early"] = Map(OptionalObject(O(reminder, "dueDateDeltaAlertContext"), "dueDateDeltaAlerts"), ^id(id alert) {
        id delta = Required(O(alert, "dueDateDelta"), @"Early reminder interval");
        return @[@(I(delta, "unit")), @(I(delta, "count"))];
    });
    Put(result, @"sectionID", [self sectionIDForReminder:reminder]);
    Put(result, @"position", [self positionForReminder:reminder]);
    return result;
}
- (id)reminder:(NSString *)identifier concealed:(BOOL)concealed error:(NSError **)error {
    // NSNull means a successful by-ID miss; nil is exclusively failure.
    return [self guard:^id {
        id object = [self rawReminder:identifier concealed:concealed];
        if (!object) return NSNull.null;
        BOOL hidden = [self rawReminder:identifier concealed:NO] == nil || [self isConcealed:object];
        if (hidden != concealed) return NSNull.null;
        return [self reminderValue:object concealed:concealed];
    } error:error];
}
- (NSDictionary<NSString *, id> *)imageAttachment:(NSString *)imageID onReminder:(NSString *)reminderID error:(NSError **)error {
    // Explicit byte reads touch exactly the requested attachment; sibling
    // attachments (undownloaded or oversized) never participate.
    return [self guard:^id {
        id reminder = [self existingReminder:reminderID];
        id attachments = OptionalObject(O(reminder, "attachmentContext"), "imageAttachments") ?: @[];
        id image = nil;
        for (id candidate in attachments) if (SameID(ObjectID(candidate), imageID)) { image = candidate; break; }
        if (!image) Refuse(RNErrorNotFound, @"Image attachment not found");
        NSURL *url = O(image, "fileURL");
        if (!url) Refuse(RNErrorNotFound, @"Image attachment has no local file URL; it may not be downloaded from iCloud yet. Open Reminders to download it, then retry.");
        if (I(image, "fileSize") > 16 * 1024 * 1024) Refuse(RNErrorUnsupported, @"Native image exceeds 16 MiB transport limit");
        NSError *fileError = nil;
        NSData *bytes = [self readImageAtURL:url error:&fileError];
        if (!bytes) RefuseImageRead(url, fileError);
        if (bytes.length > 16 * 1024 * 1024) Refuse(RNErrorUnsupported, @"Native image exceeds 16 MiB transport limit");
        if (bytes.length == 0) Refuse(RNErrorBackend, @"Native image attachment is empty");
        return @{@"id": ObjectID(image), @"type": Required(O(image, "uti"), @"Image content type"),
            @"fileName": url.lastPathComponent, @"data": bytes};
    } error:error];
}
- (NSArray *)valuesForReminderIDs:(NSArray<NSString *> *)identifiers {
    [self cacheReminders:identifiers concealed:NO];
    NSMutableSet *listIDs = [NSMutableSet set];
    NSArray *objects = Map(identifiers, ^id(NSString *identifier) {
        id reminder = [self existingReminder:identifier];
        [listIDs addObject:Required(ID(O(reminder, "listID")), @"Reminder list")];
        return reminder;
    });
    for (NSString *listID in listIDs) if (![self rawSections:[self list:listID]].count) [_sectionlessLists addObject:listID];
    return Map(objects, ^id(id reminder) { return [self reminderValue:reminder concealed:NO]; });
}
- (NSArray *)remindersInList:(NSString *)listID identifiers:(NSArray<NSString *> *)identifiers error:(NSError **)error {
    return [self guard:^id {
        if (identifiers) return [self valuesForReminderIDs:identifiers];
        NSMutableArray *values = [NSMutableArray array];
        for (id list in [self targetLists:listID])
            [values addObjectsFromArray:[self valuesForReminderIDs:ObjectIDs([self rawReminders:list], @"Reminder ID")]];
        return values;
    } error:error];
}
- (NSArray *)remindersMatchingTitle:(NSString *)title error:(NSError **)error {
    return [self guard:^id {
        id predicate = Required(O1(C(@"REMReminderPredicateDescriptor"), "predicateDescriptorForRemindersWithTitleEquals:", title), @"Title predicate");
        id rows = Fetch3(self->_store, "fetchRemindersMatchingPredicateDescriptor:sortDescriptors:options:error:",
            @"Fetch reminders matching title", predicate, @[], O(C(@"REMReminderFetchOptions"), "defaultFetchOptions"));
        return [self valuesForReminderIDs:ObjectIDs(rows, @"Title match ID")];
    } error:error];
}
// Native search owns the ordered page. Hydrate that page in one batch: search
// storages can omit attachments and early alerts even with fetch options enabled.
- (NSArray *)searchRemindersWithCriteria:(NSArray<NSDictionary *> *)criteria limit:(NSInteger)limit offset:(NSInteger)offset error:(NSError **)error {
    return [self guard:^id {
        NSDictionary *parameters = @{@"criteria": criteria, @"fetchLimit": @(limit), @"fetchOffset": @(offset),
            @"reminderFetchOptions": @{@"includeConcealed": @NO, @"includeDueDateDeltaAlerts": @YES}};
        id rows = [self invoke:@"REMSiriSearchDataView_RemindersByCriteriaInvocation" parameters:parameters storages:@{}];
        return [self valuesForReminderIDs:UUIDs(rows, @"objectIDUUID")];
    } error:error];
}
- (NSArray *)smartListsWithError:(NSError **)error {
    return [self guardedRows:^NSArray *{ return [self rawSmartLists]; } project:^id(id smart) {
        id context = Required(O(smart, "customContext"), @"Custom smart-list context");
        NSMutableDictionary *value = [@{@"id": ObjectID(smart), @"name": Required(O(context, "name"), @"Smart-list name"),
            @"filterData": Required(O(smart, "filterData"), @"Smart-list filter")} mutableCopy];
        Put(value, @"color", ColorValue(O(context, "color")));
        Put(value, @"icon", OptionalObject(O(context, "badge"), "rawValue"));
        return value;
    } error:error];
}
- (NSArray *)contentsOfSmartList:(NSString *)identifier includeCompleted:(BOOL)completed error:(NSError **)error {
    return [self guard:^id {
        id smart = [self find:identifier in:[self rawSmartLists]];
        NSDictionary *parameters = @{@"smartList": @{@"objectIDUUID": ObjectID(smart)}, @"sortingStyle": @{@"base": @"default"},
            @"showCompleted": @{@"base": completed ? @"on" : @"off"}, @"countCompleted": @NO,
            @"remindersPrefetch": @{@"base": @"none"}, @"fetchSubtasks": @"off", @"shouldFetchManualOrderingID": @NO};
        id account = Required(O(smart, "account"), @"Smart-list account");
        NSDictionary *storages = @{O(smart, "objectID"): Required(O(smart, "storage"), @"Smart-list storage"),
            O(account, "objectID"): Required(O(account, "storage"), @"Account storage")};
        NSDictionary *decoded = [self invoke:@"REMRemindersListDataView_CustomSmartListInvocation" parameters:parameters storages:storages];
        return UUIDRows(DictionaryValue(decoded[@"model"], @"reminders"), @"objectID", @"uuid");
    } error:error];
}
- (NSArray *)templatesWithError:(NSError **)error {
    return [self guardedRows:^NSArray *{ return [self rawTemplates]; } project:^id(id item) {
        NSMutableDictionary *value = [@{@"id": ObjectID(item), @"name": Required(O(item, "name"), @"Template name")} mutableCopy];
        Put(value, @"color", ColorValue(O(item, "color")));
        Put(value, @"icon", O(item, "badgeEmblem"));
        return value;
    } error:error];
}

- (void)applyList:(NSDictionary *)fields change:(id)change request:(id)request account:(id)account {
    if (fields[@"name"]) V1(O(change, "storage"), "setName:", fields[@"name"]);
    if (fields[@"color"]) V1(change, "setColor:", Color(Nullable(fields[@"color"])));
    if (fields[@"icon"]) V1(O(change, "appearanceContext"), "setBadge:", Badge(Nullable(fields[@"icon"])));
    if (fields[@"pinned"]) SB(change, "setIsPinned:", [fields[@"pinned"] boolValue]);
    if (fields[@"groceries"]) {
        id grocery = Required(O(change, "groceryContextChangeItem"), @"Groceries context");
        if ([fields[@"groceries"] boolValue] && !O(grocery, "groceryLocaleID")) V1(grocery, "setGroceryLocaleID:", NSLocale.currentLocale.localeIdentifier);
        SB(grocery, "setShouldCategorizeGroceryItems:", [fields[@"groceries"] boolValue]);
    }
    if (fields[@"sorting"]) V1(O(change, "storage"), "setSortingStyle:", fields[@"sorting"]);
    if (fields[@"groupID"]) {
        id group = Nullable(fields[@"groupID"]);
        id container = group ? O(O1(request, "updateList:", [self group:group]), "sublistContext") : O1(request, "updateAccount:", account);
        V1(container, "addListChangeItem:", change);
    }
    NSDictionary *position = fields[@"position"];
    if (position) {
        id neighbor = [self list:position[@"id"]];
        id parent = O(neighbor, "parentList");
        id container = parent ? O(O1(request, "updateList:", parent), "sublistContext") : O1(request, "updateAccount:", account);
        V2(container, [position[@"after"] boolValue] ? "insertListChangeItem:afterListChangeItem:" : "insertListChangeItem:beforeListChangeItem:", change, O1(request, "updateList:", neighbor));
    }
}
- (NSString *)createList:(NSString *)name changes:(NSDictionary *)changes error:(NSError **)error {
    return [self creating:^id(id request) {
        id account = [self account];
        id change = Required(O3(request, "addListWithName:toAccountChangeItem:listObjectID:", name, O1(request, "updateAccount:", account), nil), @"Create list");
        [self applyList:changes change:change request:request account:account];
        return change;
    } error:error];
}
- (BOOL)updateList:(NSString *)identifier changes:(NSDictionary *)changes error:(NSError **)error {
    return [self updating:^id { return [self list:identifier]; } selector:"updateList:" apply:^(id list, id change, id request) {
        [self applyList:changes change:change request:request account:O(list, "account")];
    } error:error];
}
- (BOOL)deleteList:(NSString *)identifier error:(NSError **)error {
    return [self remove:^id { return [self list:identifier]; } updating:"updateList:" selector:"removeFromParent" error:error];
}
- (NSString *)createGroup:(NSString *)name error:(NSError **)error {
    return [self creating:^id(id request) {
        return Required(O2(request, "addGroupWithName:toAccountGroupContextChangeItem:", name, O(O1(request, "updateAccount:", [self account]), "groupContext")), @"Create group");
    } error:error];
}
- (BOOL)renameGroup:(NSString *)identifier name:(NSString *)name error:(NSError **)error {
    return [self updating:^id { return [self group:identifier]; } selector:"updateList:" apply:^(id group, id change, id request) {
        V1(O(change, "storage"), "setName:", name);
    } error:error];
}
- (BOOL)deleteGroup:(NSString *)identifier error:(NSError **)error {
    return [self remove:^id { return [self group:identifier]; } updating:"updateList:" selector:"removeFromParent" error:error];
}
static id SectionContext(id request, id list) {
    return Required(O(O1(request, "updateList:", list), "sectionsContextChangeItem"), @"Section context");
}
static void OrderSection(id context, NSArray *sections, id section, NSDictionary *position) {
    NSString *anchor = DictionaryValue(position, @"id");
    NSNumber *after = DictionaryValue(position, @"after");
    if (!ParseUUID(anchor) || ![after isKindOfClass:NSNumber.class] || CFGetTypeID((__bridge CFTypeRef)after) != CFBooleanGetTypeID())
        Refuse(RNErrorInvalidInput, @"Invalid section position");
    id sectionID = O(section, "objectID");
    NSString *identifier = Required(ID(sectionID), @"Ordered section ID");
    if (SameID(identifier, anchor)) Refuse(RNErrorInvalidInput, @"A section cannot be its own neighbor");
    if (![sections isKindOfClass:NSArray.class]) Refuse(RNErrorBackend, @"Invalid section order");
    NSMutableArray *order = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    NSUInteger index = NSNotFound;
    for (id item in sections) {
        id objectID = O(item, "objectID");
        NSString *existing = [Required(ID(objectID), @"Ordered section ID") uppercaseString];
        if ([seen containsObject:existing]) Refuse(RNErrorBackend, @"Duplicate section in native order");
        [seen addObject:existing];
        if (SameID(existing, identifier)) continue;
        if (SameID(existing, anchor)) index = order.count;
        [order addObject:objectID];
    }
    if (index == NSNotFound) Refuse(RNErrorNotFound, @"Section anchor is not in the target list");
    [order insertObject:sectionID atIndex:index + after.boolValue];
    V1(context, "setUnsavedSectionIDsOrdering:", order);
    SB(context, "setShouldUpdateSectionsOrdering:", YES);
}
- (NSString *)createSection:(NSString *)name list:(NSString *)listID position:(NSDictionary *)position error:(NSError **)error {
    return [self creating:^id(id request) {
        id list = [self list:listID];
        // The fetch is the persisted order; add and order share one unsaved context.
        NSArray *sections = position ? [self rawSections:list] : nil;
        id context = SectionContext(request, list);
        id change = Required(O2(request, "addListSectionWithDisplayName:toListSectionContextChangeItem:", name, context), @"Create section");
        if (position) OrderSection(context, sections, change, position);
        return change;
    } error:error];
}
- (BOOL)updateSection:(NSString *)identifier list:(NSString *)listID changes:(NSDictionary *)changes error:(NSError **)error {
    return [self guardBool:^{
        id list = [self list:listID];
        NSArray *sections = [self rawSections:list];
        id section = [self find:identifier in:sections], request = [self request];
        if (changes[@"name"]) V1(O1(request, "updateListSection:", section), "setDisplayName:", changes[@"name"]);
        if (changes[@"position"]) OrderSection(SectionContext(request, list), sections, section, changes[@"position"]);
        [self commit:request];
    } error:error];
}
- (BOOL)deleteSection:(NSString *)identifier list:(NSString *)listID error:(NSError **)error {
    return [self remove:^id { return [self section:identifier list:[self list:listID]]; } updating:"updateListSection:" selector:"removeFromList" error:error];
}
- (void)applySmart:(NSDictionary *)fields change:(id)change {
    id context = Required(O(change, "customContext"), @"Custom smart-list context");
    if (fields[@"name"]) V1(context, "setName:", fields[@"name"]);
    if (fields[@"color"]) V1(context, "setColor:", Color(Nullable(fields[@"color"])));
    if (fields[@"icon"]) V1(context, "setBadge:", Badge(Nullable(fields[@"icon"])));
    if (fields[@"filterData"]) {
        V1(change, "setFilterData:", fields[@"filterData"]);
        id storage = O(change, "storage");
        if (I(storage, "minimumSupportedVersion") < 20220430) SI(storage, "setMinimumSupportedVersion:", 20220430);
        if (I(storage, "effectiveMinimumSupportedVersion") < 20220430) SI(storage, "setEffectiveMinimumSupportedVersion:", 20220430);
    }
}
- (NSString *)createSmartList:(NSString *)name changes:(NSDictionary *)changes error:(NSError **)error {
    return [self creating:^id(id request) {
        id change = Required(O3(request, "addCustomSmartListWithName:toAccountChangeItem:smartListObjectID:", name, O1(request, "updateAccount:", [self account]), nil), @"Create smart list");
        [self applySmart:changes change:change];
        return change;
    } error:error];
}
- (BOOL)updateSmartList:(NSString *)identifier changes:(NSDictionary *)changes error:(NSError **)error {
    return [self updating:^id { return [self find:identifier in:[self rawSmartLists]]; } selector:"updateSmartList:" apply:^(id smart, id change, id request) {
        [self applySmart:changes change:change];
    } error:error];
}
- (BOOL)deleteSmartList:(NSString *)identifier error:(NSError **)error {
    return [self updating:^id { return [self find:identifier in:[self rawSmartLists]]; } selector:"updateSmartList:" apply:^(id smart, id change, id request) {
        V1(change, "removeFromParentWithAccountChangeItem:", O1(request, "updateAccount:", Required(O(smart, "account"), @"Smart-list account")));
    } error:error];
}
- (NSString *)createTemplate:(NSString *)name list:(NSString *)listID includeCompleted:(BOOL)completed error:(NSError **)error {
    return [self creating:^id(id request) {
        id list = [self list:listID];
        id configuration = Required(((id (*)(id, SEL, id, BOOL))objc_msgSend)([C(@"REMTemplateConfiguration") alloc], Selector("initWithSourceListID:shouldSaveCompleted:"), O(list, "objectID"), completed), @"Template configuration");
        return Required(O3(request, "addTemplateWithName:configuration:toAccountChangeItem:", name, configuration, O1(request, "updateAccount:", O(list, "account"))), @"Create template");
    } error:error];
}
- (NSString *)useTemplate:(NSString *)identifier name:(NSString *)name error:(NSError **)error {
    return [self creating:^id(id request) {
        id item = [self find:identifier in:[self rawTemplates]];
        id change = Required(O2(request, "addListUsingTemplate:toAccountChangeItem:", item, O1(request, "updateAccount:", [self account])), @"Instantiate template");
        if (name) V1(O(change, "storage"), "setName:", name);
        return change;
    } error:error];
}
- (BOOL)deleteTemplate:(NSString *)identifier error:(NSError **)error {
    return [self remove:^id { return [self find:identifier in:[self rawTemplates]]; } updating:"updateTemplate:" selector:"removeFromParentAccount" error:error];
}

- (void)setSection:(id)sectionID change:(id)change list:(id)list request:(id)request {
    id section = sectionID ? [self section:sectionID list:list] : list;
    id context = SectionContext(request, list);
    id existing = O(context, "unsavedMembershipsOfRemindersInSections");
    NSMutableDictionary *members = [NSMutableDictionary dictionary];
    if (existing) [members addEntriesFromDictionary:O(existing, "membershipByMemberIdentifier") ?: @{}];
    NSUUID *memberUUID = O(O(change, "objectID"), "uuid");
    NSUUID *groupUUID = O(O(section, "objectID"), "uuid"); // Never nil: nil traps in native code.
    members[Required(memberUUID, @"Section member UUID")] = Required(((id (*)(id, SEL, id, id, BOOL, id))objc_msgSend)([C(@"REMMembership") alloc],
        Selector("initWithMemberIdentifier:groupIdentifier:isObsolete:modifiedOn:"), memberUUID, Required(groupUUID, @"Section group UUID"), NO, NSDate.date), @"Section membership");
    V1(context, "setUnsavedMembershipsOfRemindersInSections:", O1([C(@"REMMemberships") alloc], "initWithMembershipByMemberIdentifier:", members));
}
- (void)setRepeat:(id)spec change:(id)change {
    V(change, "removeAllRecurrenceRules");
    if (!spec) return;
    NSMutableArray *weekdays = [NSMutableArray array];
    for (NSArray *pair in spec[@"weekdays"] ?: @[]) [weekdays addObject:Required(((id (*)(id, SEL, NSInteger, NSInteger))objc_msgSend)(C(@"REMRecurrenceDayOfWeek"), Selector("dayOfWeek:weekNumber:"), [pair[0] integerValue], [pair[1] integerValue]), @"Recurrence weekday")];
    id end = nil;
    if (spec[@"endDate"]) end = O1(C(@"REMRecurrenceEnd"), "recurrenceEndWithEndDate:", spec[@"endDate"]);
    if (spec[@"count"]) end = ((id (*)(id, SEL, NSUInteger))objc_msgSend)(C(@"REMRecurrenceEnd"), Selector("recurrenceEndWithOccurrenceCount:"), [spec[@"count"] unsignedIntegerValue]);
    Required(((id (*)(id, SEL, NSInteger, NSInteger, id, id, id, id, id, id, id))objc_msgSend)(change,
        Selector("addRecurrenceRuleWithFrequency:interval:daysOfTheWeek:daysOfTheMonth:monthsOfTheYear:weeksOfTheYear:daysOfTheYear:setPositions:end:"),
        [spec[@"frequency"] integerValue], [spec[@"interval"] integerValue], weekdays.count ? weekdays : nil,
        [spec[@"daysOfTheMonth"] count] ? spec[@"daysOfTheMonth"] : nil, [spec[@"monthsOfTheYear"] count] ? spec[@"monthsOfTheYear"] : nil, nil, nil, nil, end), @"Add recurrence rule");
}
static void RemoveAlarms(id change, BOOL (^matches)(id)) {
    for (id alarm in [O(change, "alarms") copy])
        if (matches(O(alarm, "trigger"))) V1(change, "removeAlarm:", alarm);
}
static id SubtaskContext(id request, id parent) {
    return O(O1(request, "updateReminder:", parent), "subtaskContext");
}
// Edge placement reads the target lane out of the persisted manual order and
// inserts against the first item already sitting there. A lone item is a no-op.
- (void)placeAtEdge:(NSString *)edge fields:(NSDictionary *)fields change:(id)change reminder:(id)reminder
               list:(id)list target:(id)target request:(id)request {
    BOOL first = [edge isEqualToString:@"first"];
    if (!first && ![edge isEqualToString:@"last"]) Refuse(RNErrorInvalidInput, @"Invalid edge position");
    id effectiveParentID;
    if (fields[@"parentID"]) effectiveParentID = Nullable(fields[@"parentID"]);
    else if (reminder && SameID(ObjectID(target), ObjectID(list))) effectiveParentID = ID(O(reminder, "parentReminderID"));
    else effectiveParentID = nil;
    NSString *effectiveSectionID = nil;
    if (!effectiveParentID) {
        if (fields[@"sectionID"]) effectiveSectionID = Nullable(fields[@"sectionID"]);
        else if (reminder && SameID(ObjectID(target), ObjectID(list))) effectiveSectionID = [self sectionIDForReminder:reminder];
    }
    id order = O(target, "reminderIDsOrdering");
    NSArray *objects = [order isKindOfClass:NSOrderedSet.class] ? [order array] : order;
    if (![objects isKindOfClass:NSArray.class]) objects = @[]; // An unranked list has no lane yet.
    NSArray *sequence = first ? objects : [[objects reverseObjectEnumerator] allObjects];
    id match = nil;
    for (id objectID in sequence) {
        NSString *identifier = Required(ID(objectID), @"Ordered reminder ID");
        // Compare the pre-save reminder: this save may already have reparented the change item.
        id candidate = SameID(identifier, ObjectID(change)) ? reminder : [self rawReminder:identifier concealed:NO];
        if (!candidate || [self isConcealed:candidate]) continue;
        if (!SameOptional(ID(O(candidate, "parentReminderID")), effectiveParentID)) continue;
        if (!SameOptional([self sectionIDForReminder:candidate], effectiveSectionID)) continue;
        match = candidate;
        break;
    }
    if (!match || SameID(ObjectID(match), ObjectID(change))) return;
    id container = effectiveParentID ? SubtaskContext(request, [self existingReminder:effectiveParentID]) : O1(request, "updateList:", target);
    V2(container, first ? "insertReminderChangeItem:beforeReminderChangeItem:" : "insertReminderChangeItem:afterReminderChangeItem:",
        change, O1(request, "updateReminder:", match));
}
- (void)applyReminder:(NSDictionary *)fields change:(id)change reminder:(id)reminder list:(id)list request:(id)request {
    if (fields[@"title"]) V1(change, "setTitleAsString:", fields[@"title"]);
    if (fields[@"notes"]) V1(change, "setNotesAsString:", Nullable(fields[@"notes"]));
    if (fields[@"priority"]) {
        NSUInteger priority = [fields[@"priority"] unsignedIntegerValue];
        if (priority != 0 && priority != 1 && priority != 5 && priority != 9) Refuse(RNErrorInvalidInput, @"Invalid native priority");
        ((void (*)(id, SEL, NSUInteger))objc_msgSend)(change, Selector("setPriority:"), priority);
    }
    if (fields[@"flagged"]) SI(change, "setFlagged:", [fields[@"flagged"] boolValue] ? 1 : 0);
    if (fields[@"urgent"]) SB(O(change, "urgentAlarmContext"), "setIsUrgentStateEnabledForCurrentUser:", [fields[@"urgent"] boolValue]);
    if (fields[@"due"]) {
        // Only remove date triggers: changing a due date must not erase location alarms.
        RemoveAlarms(change, ^BOOL(id trigger) { return [trigger isKindOfClass:C(@"REMAlarmDateTrigger")]; });
        id due = Nullable(fields[@"due"]);
        V1(change, due ? "setDueDateComponentsWithAlarmsIfNeeded:" : "setDueDateComponents:", due);
    }
    if (fields[@"start"]) V1(change, "setStartDateComponents:", Nullable(fields[@"start"]));
    if (fields[@"repeat"]) [self setRepeat:Nullable(fields[@"repeat"]) change:change];
    if (fields[@"tags"]) {
        id context = O(change, "hashtagContext"); V(context, "removeAllHashtags");
        for (NSString *tag in fields[@"tags"]) Required(((id (*)(id, SEL, NSInteger, id))objc_msgSend)(context, Selector("addHashtagWithType:name:"), 0, tag), @"Add tag");
    }
    id target = fields[@"listID"] ? [self list:fields[@"listID"]] : list;
    if (fields[@"listID"] && !SameID(ObjectID(target), ObjectID(list))) V1(O1(request, "updateList:", target), "addReminderChangeItem:", change);
    if (fields[@"parentID"]) {
        id parentID = Nullable(fields[@"parentID"]);
        id parent = parentID ? [self existingReminder:parentID] : nil;
        if (parent && !SameID(ID(O(parent, "listID")), ObjectID(target))) Refuse(RNErrorInvalidInput, @"Parent must be in target list");
        if (parent && O(parent, "parentReminderID")) Refuse(RNErrorInvalidInput, @"Subtasks cannot contain subtasks");
        if (SameID(parentID, ObjectID(change))) Refuse(RNErrorInvalidInput, @"Self parenting is forbidden");
        if (!parent && reminder && O(reminder, "parentReminderID")) V(change, "removeFromParentReminder");
        id container = parent ? SubtaskContext(request, parent) : O1(request, "updateList:", target);
        V1(container, "addReminderChangeItem:", change);
    }
    if (fields[@"sectionID"]) [self setSection:Nullable(fields[@"sectionID"]) change:change list:target request:request];
    if (fields[@"early"]) {
        id context = O(change, "dueDateDeltaAlertContext"); V(context, "removeAllFetchedDueDateDeltaAlerts");
        for (NSArray *pair in fields[@"early"]) {
            NSInteger unit = [pair[0] integerValue];
            if (unit < 0 || unit > 4) Refuse(RNErrorInvalidInput, @"Invalid early-alert unit");
            id delta = Required(((id (*)(id, SEL, NSInteger, NSInteger))objc_msgSend)([C(@"REMDueDateDeltaInterval") alloc], Selector("initWithUnit:count:"), unit, [pair[1] integerValue]), @"Early-alert interval");
            Required(O1(context, "addDueDateDeltaAlertWithDueDateDelta:", delta), @"Add early alert");
        }
    }
    if (fields[@"location"]) {
        RemoveAlarms(change, ^BOOL(id trigger) { return PlaceValue(trigger) != nil; });
        NSDictionary *place = Nullable(fields[@"location"]);
        if (place) {
            id trigger;
            if (place[@"vehicle"]) {
                NSInteger event = [place[@"vehicle"] integerValue];
                if (event != 1 && event != 2) Refuse(RNErrorInvalidInput, @"Invalid vehicle event");
                trigger = ((id (*)(id, SEL, NSInteger))objc_msgSend)([C(@"REMAlarmVehicleTrigger") alloc], Selector("initWithEvent:"), event);
            } else {
                NSInteger proximity = [place[@"proximity"] integerValue];
                if (proximity != 1 && proximity != 2) Refuse(RNErrorInvalidInput, @"Invalid location proximity");
                id location = Required(O1([C(@"REMStructuredLocation") alloc], "initWithTitle:", place[@"title"]), @"Structured location");
                SD(location, "setLatitude:", [place[@"latitude"] doubleValue]); SD(location, "setLongitude:", [place[@"longitude"] doubleValue]); SD(location, "setRadius:", [place[@"radius"] doubleValue]);
                V1(location, "setAddress:", place[@"address"]);
                trigger = ((id (*)(id, SEL, id, NSInteger))objc_msgSend)([C(@"REMAlarmLocationTrigger") alloc], Selector("initWithStructuredLocation:proximity:"), location, proximity);
            }
            Required(O1(change, "addAlarmWithTrigger:", Required(trigger, @"Location trigger")), @"Add location alarm");
        }
    }
    if (fields[@"contact"]) {
        NSDictionary *contact = Nullable(fields[@"contact"]);
        // Contact handles and the "When Messaging" alarm trigger move together.
        RemoveAlarms(change, ^BOOL(id trigger) { return [trigger isKindOfClass:C(@"REMAlarmContactTrigger")]; });
        id rep = contact ? Required(O2([C(@"REMContactRepresentation") alloc], "initWithPhones:emails:", contact[@"phones"], contact[@"emails"]), @"Contact representation") : nil;
        V1(change, "setContactHandles:", rep);
        if (rep) Required(O1(change, "addAlarmWithTrigger:",
            Required(O1([C(@"REMAlarmContactTrigger") alloc], "initWithContactRepresentation:", rep), @"Contact trigger")), @"Add contact alarm");
    }
    if (fields[@"url"]) {
        id context = O(change, "attachmentContext"); V(context, "removeURLAttachments");
        if (Nullable(fields[@"url"])) Required(O1(context, "setURLAttachmentWithURL:", [NSURL URLWithString:fields[@"url"]]), @"Set URL attachment");
    }
    if (fields[@"removeImages"]) {
        id context = O(change, "attachmentContext");
        for (NSString *identifier in fields[@"removeImages"]) {
            id image = [self find:identifier in:O(context, "imageAttachments") ?: @[]];
            V1(context, "removeAttachment:", image);
        }
    }
    for (NSDictionary *image in fields[@"addImages"] ?: @[])
        AttachImage(O(change, "attachmentContext"), "addImageAttachmentWithURL:width:height:error:",
            image[@"url"], [image[@"width"] unsignedIntegerValue], [image[@"height"] unsignedIntegerValue]);
    if (fields[@"assigneeID"]) {
        id context = O(change, "assignmentContext"); V(context, "removeAllAssignments");
        NSString *assigneeID = Nullable(fields[@"assigneeID"]);
        if (assigneeID) {
            NSArray *members = [self sharees:target]; BOOL joined = NO;
            for (NSDictionary *member in members) if (SameID(member[@"id"], assigneeID) && [member[@"status"] integerValue] == 1) joined = YES;
            if (!joined) Refuse(RNErrorInvalidInput, @"Assignee must be an already joined list member");
            NSString *originator = Required(O(O(target, "storage"), "currentUserShareParticipantID"), @"Current shared-list participant");
            NSArray *sharees = Required(O(O(target, "shareeContext"), "sharees"), @"Shared-list members");
            id assignee = [self find:assigneeID in:sharees], sender = [self find:originator in:sharees];
            Required(((id (*)(id, SEL, id, id, NSInteger))objc_msgSend)(context, Selector("addAssignmentWithAssignee:originator:status:"), assignee, sender, 0), @"Assign reminder");
        }
    }
    NSDictionary *position = fields[@"position"];
    if (position) {
        NSString *edge = position[@"edge"];
        if (edge) {
            [self placeAtEdge:edge fields:fields change:change reminder:reminder list:list target:target request:request];
        } else {
            id neighbor = [self existingReminder:position[@"id"]];
            if (!SameID(ID(O(neighbor, "listID")), ObjectID(target)) || SameID(ObjectID(neighbor), ObjectID(change))) Refuse(RNErrorInvalidInput, @"Invalid reminder neighbor");
            id parentID = O(neighbor, "parentReminderID");
            id container = parentID ? SubtaskContext(request, [self existingReminder:ID(parentID)]) : O1(request, "updateList:", target);
            V2(container, [position[@"after"] boolValue] ? "insertReminderChangeItem:afterReminderChangeItem:" : "insertReminderChangeItem:beforeReminderChangeItem:", change, O1(request, "updateReminder:", neighbor));
        }
    }
    if (fields[@"completed"]) {
        SB(request, "setCloneCompletedRecurrentRemindersAtSave:", YES);
        SB(change, "setCompleted:", [fields[@"completed"] boolValue]);
    }
}
- (NSString *)createReminderInList:(NSString *)listID title:(NSString *)title changes:(NSDictionary *)changes error:(NSError **)error {
    return [self creating:^id(id request) {
        id list = [self list:listID];
        id change = Required(O2(request, "addReminderWithTitle:toListChangeItem:", title, O1(request, "updateList:", list)), @"Create reminder");
        [self applyReminder:changes change:change reminder:nil list:list request:request];
        return change;
    } error:error];
}
- (BOOL)updateReminder:(NSString *)identifier changes:(NSDictionary *)changes error:(NSError **)error {
    return [self guardBool:^{
        id reminder = [self existingReminder:identifier], list = [self list:ID(O(reminder, "listID"))], request = [self request];
        id parentChange = O1(request, "updateReminder:", reminder);
        [self applyReminder:changes change:parentChange reminder:reminder list:list request:request];
        if (changes[@"listID"] && !SameID(changes[@"listID"], ObjectID(list))) {
            // A parent crosses lists with its subtree in this one request, never in looped saves.
            id context = O(reminder, "subtaskContext");
            NSArray *children = context ? Fetch(context, "fetchRemindersWithError:") : @[];
            id target = [self list:changes[@"listID"]];
            for (id child in children) {
                id childChange = O1(request, "updateReminder:", child);
                V1(childChange, "setListID:", O(target, "objectID"));
                V(O(childChange, "assignmentContext"), "removeAllAssignments");
                V1(SubtaskContext(request, reminder), "addReminderChangeItem:", childChange);
            }
        }
        [self commit:request];
    } error:error];
}
- (BOOL)softDeleteReminders:(NSArray<NSString *> *)identifiers error:(NSError **)error {
    return [self guardBool:^{
        id request = [self request];
        for (NSString *identifier in identifiers) V(O1(request, "updateReminder:", [self existingReminder:identifier]), "removeFromList");
        if (identifiers.count) [self commit:request];
    } error:error];
}
- (BOOL)restoreReminders:(NSArray<NSString *> *)identifiers toList:(NSString *)listID parentID:(NSString *)expectedParentID error:(NSError **)error {
    return [self guardBool:^{
        id list = [self list:listID], request = [self request];
        if (!identifiers.count) Refuse(RNErrorInvalidInput, @"Restore requires a root ID");
        NSString *rootID = identifiers.firstObject;
        id root = [self rawReminder:rootID concealed:YES];
        if (!root || ([self rawReminder:rootID concealed:NO] != nil && ![self isConcealed:root])) Refuse(RNErrorNotFound, @"Restorable reminder not found");
        NSString *nativeParentID = ID(O(root, "parentReminderID"));
        if (nativeParentID && expectedParentID && !SameID(nativeParentID, expectedParentID))
            Refuse(RNErrorInvalidInput, @"Deleted reminder parent differs from journal evidence");
        NSString *parentID = nativeParentID ?: expectedParentID;
        id parent = parentID ? [self existingReminder:parentID] : nil;
        if (parent && (!SameID(ID(O(parent, "listID")), listID) || O(parent, "parentReminderID") || identifiers.count > 1))
            Refuse(RNErrorInvalidInput, @"Restored subtask needs an active top-level parent in the target list and no children");
        NSArray *childIDs = [identifiers subarrayWithRange:NSMakeRange(1, identifiers.count - 1)];
        NSMutableSet *seen = [NSMutableSet setWithObject:rootID.uppercaseString];
        for (NSString *identifier in childIDs) {
            if ([seen containsObject:identifier.uppercaseString]) Refuse(RNErrorInvalidInput, @"Duplicate restore ID");
            [seen addObject:identifier.uppercaseString];
            // Deleted children can retain an obsolete listID and lose their visible
            // parent pointer. Journal/root evidence supplies membership; only a
            // contradictory surviving pointer is a definite pre-save refusal.
            id child = Fetch1(self->_store, "fetchReminderIncludingMarkedForDeleteWithObjectID:error:", [self reminderObjectID:identifier]);
            NSString *childParentID = ID(O(child, "parentReminderID"));
            if (childParentID && !SameID(childParentID, rootID)) Refuse(RNErrorInvalidInput, @"Known child now belongs to a different parent");
            V1(O1(request, "updateReminder:", child), "setListID:", O(list, "objectID"));
        }
        V1(O1(request, "updateList:", list), "undeleteRemindersWithoutUndoWithIDs:", @[[self reminderObjectID:rootID]]);
        if (parent) V1(SubtaskContext(request, parent), "addReminderChangeItem:", O1(request, "updateReminder:", root));
        [self commit:request];
        NSMutableSet *receipt = [NSMutableSet setWithArray:_lastSavedReminderIDs];
        _activeCache = [NSMutableDictionary dictionary];
        id repair = nil;
        id restoredRoot = [self existingReminder:rootID];
        // Repair only missing links, in one follow-up save. A root with a parent
        // was validated above to have no children, so the two cases are exclusive.
        for (NSString *identifier in parentID ? @[rootID] : childIDs) {
            id child = parentID ? restoredRoot : [self existingReminder:identifier];
            NSString *childParentID = ID(O(child, "parentReminderID"));
            if (SameID(childParentID, parentID ?: rootID)) continue;
            if (childParentID)
                Refuse(RNErrorBackend, parentID ? @"Restored root belongs to a different parent" : @"Restored child belongs to a different parent");
            if (!repair) repair = [self request];
            id restoredParent = parentID ? [self existingReminder:parentID] : restoredRoot;
            V1(SubtaskContext(repair, restoredParent), "addReminderChangeItem:", O1(repair, "updateReminder:", child));
        }
        if (repair) [self commit:repair];
        [receipt addObjectsFromArray:_lastSavedReminderIDs];
        _lastSavedReminderIDs = [receipt.allObjects sortedArrayUsingSelector:@selector(compare:)];
    } error:error];
}
- (NSArray<NSString *> *)replaceTag:(NSString *)name replacement:(NSString *)replacement error:(NSError **)error {
    return [self guard:^id {
        NSArray *ids = [self reminderIDsForTag:name];
        NSSet *matchingIDs = [self hashtagIDsForNames:@[name]];
        if (!matchingIDs.count) Refuse(RNErrorNotFound, @"Native tag not found");
        NSSet *replacementIDs = replacement ? [self hashtagIDsForNames:@[replacement]] : [NSSet set];
        [self cacheReminders:ids concealed:NO];
        id request = [self request];
        for (NSString *identifier in ids) {
            id reminder = [self existingReminder:identifier];
            NSMutableArray *matches = [NSMutableArray array]; BOOL already = NO;
            for (id tag in O(reminder, "hashtags") ?: @[]) {
                NSString *identifier = Required(ObjectID(tag), @"Hashtag ID");
                if ([matchingIDs containsObject:identifier]) [matches addObject:tag];
                else if ([replacementIDs containsObject:identifier]) already = YES;
            }
            if (!matches.count) Refuse(RNErrorBackend, @"Native tag selection has no matching editable hashtag");
            id context = O(O1(request, "updateReminder:", reminder), "hashtagContext");
            for (id tag in matches) V1(context, "removeHashtag:", tag);
            if (replacement && !already) Required(((id (*)(id, SEL, NSInteger, id))objc_msgSend)(context, Selector("addHashtagWithType:name:"), 0, replacement), @"Replace tag");
        }
        if (ids.count) [self commit:request]; return ids;
    } error:error];
}
@end
