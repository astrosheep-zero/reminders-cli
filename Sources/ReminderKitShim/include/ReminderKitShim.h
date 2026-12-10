#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
FOUNDATION_EXPORT NSErrorDomain const RNErrorDomain;
typedef NS_ERROR_ENUM(RNErrorDomain, RNErrorCode) {
    RNErrorUnsupported = 1, RNErrorBackend = 2, RNErrorNotFound = 3,
    RNErrorInvalidInput = 4, RNErrorOutcomeUnknown = 5, RNErrorPermission = 6
};

/// Shared exception fence, also usable for public-framework authorization calls.
/// Returning nil without an NSError is converted to a backend failure.
FOUNDATION_EXPORT id _Nullable RNGuard(id _Nullable (^body)(void), NSError **error);
FOUNDATION_EXPORT NSInteger RNAuthorizationStatus(void);
/// Waits at most `timeout` seconds; an unanswered dialog fails as RNErrorPermission.
FOUNDATION_EXPORT BOOL RNRequestAuthorization(NSTimeInterval timeout, NSError **error);
/// Closed feature names only; validates class/method ABI without opening a store.
FOUNDATION_EXPORT BOOL RNPreflight(NSArray<NSString *> *features, NSError **error);

/// All private framework objects remain inside this class. Payloads contain only
/// Foundation values; keys are an internal Native translation protocol, not CLI API.
@interface RNBridge : NSObject
+ (nullable instancetype)openWithError:(NSError **)error;
/// Foundation UUID receipt captured only from this save request's tracked changes.
@property (nonatomic, readonly, copy) NSArray<NSString *> *lastSavedReminderIDs;
/// IDs added to this request during save, excluding every preexisting tracked item.
@property (nonatomic, readonly, copy) NSArray<NSString *> *lastIntroducedReminderIDs;
- (nullable NSArray<NSDictionary<NSString *, id> *> *)listsWithError:(NSError **)error;
- (nullable NSArray<NSDictionary<NSString *, id> *> *)groupsWithError:(NSError **)error;
- (nullable NSArray<NSDictionary<NSString *, id> *> *)sectionsInList:(nullable NSString *)listID error:(NSError **)error NS_SWIFT_NAME(sections(inList:));
- (nullable NSArray<NSDictionary<NSString *, id> *> *)tagCountsWithError:(NSError **)error;
- (nullable NSArray<NSString *> *)reminderIDsWithIncludedTags:(NSArray<NSString *> *)include excludedTags:(NSArray<NSString *> *)exclude matchAll:(BOOL)matchAll error:(NSError **)error;
- (nullable NSString *)defaultListWithError:(NSError **)error;
- (BOOL)validateRecoveryForList:(NSString *)listID error:(NSError **)error;
- (BOOL)validateSmartListCreationWithError:(NSError **)error;
/// Successful miss returns NSNull; all failures return nil plus error.
/// Always metadata-only: attachment files are never opened here.
- (nullable id)reminder:(NSString *)identifier concealed:(BOOL)concealed error:(NSError **)error;
/// Bytes for exactly one attachment on one active reminder.
- (nullable NSDictionary<NSString *, id> *)imageAttachment:(NSString *)imageID onReminder:(NSString *)reminderID error:(NSError **)error NS_SWIFT_NAME(imageAttachment(_:onReminder:));
/// Full models in requested ID order, or exhaustive list enumeration when IDs are nil.
/// Each selected batch is hydrated together, including completed reminders and children.
- (nullable NSArray<NSDictionary<NSString *, id> *> *)remindersInList:(nullable NSString *)listID identifiers:(nullable NSArray<NSString *> *)identifiers error:(NSError **)error NS_SWIFT_NAME(reminders(inList:identifiers:));
- (nullable NSArray<NSDictionary<NSString *, id> *> *)remindersMatchingTitle:(NSString *)title error:(NSError **)error NS_SWIFT_NAME(reminders(matchingTitle:));
/// Native criteria matching/order/paging; hydrates the returned ID page in one batch.
- (nullable NSArray<NSDictionary<NSString *, id> *> *)searchRemindersWithCriteria:(NSArray<NSDictionary<NSString *, id> *> *)criteria limit:(NSInteger)limit offset:(NSInteger)offset error:(NSError **)error NS_SWIFT_NAME(searchReminders(criteria:limit:offset:));
- (nullable NSArray<NSDictionary<NSString *, id> *> *)smartListsWithError:(NSError **)error;
- (nullable NSArray<NSString *> *)contentsOfSmartList:(NSString *)identifier includeCompleted:(BOOL)completed error:(NSError **)error;
- (nullable NSArray<NSDictionary<NSString *, id> *> *)templatesWithError:(NSError **)error;

- (nullable NSString *)createReminderInList:(NSString *)listID title:(NSString *)title changes:(NSDictionary *)changes error:(NSError **)error;
- (BOOL)updateReminder:(NSString *)identifier changes:(NSDictionary *)changes error:(NSError **)error;
- (BOOL)softDeleteReminders:(NSArray<NSString *> *)identifiers error:(NSError **)error;
- (BOOL)restoreReminders:(NSArray<NSString *> *)identifiers toList:(NSString *)listID parentID:(nullable NSString *)parentID error:(NSError **)error;
- (nullable NSString *)createList:(NSString *)name changes:(NSDictionary *)changes error:(NSError **)error;
- (BOOL)updateList:(NSString *)identifier changes:(NSDictionary *)changes error:(NSError **)error;
- (BOOL)deleteList:(NSString *)identifier error:(NSError **)error;
- (nullable NSString *)createGroup:(NSString *)name error:(NSError **)error;
- (BOOL)renameGroup:(NSString *)identifier name:(NSString *)name error:(NSError **)error;
- (BOOL)deleteGroup:(NSString *)identifier error:(NSError **)error;
- (nullable NSString *)createSection:(NSString *)name list:(NSString *)listID position:(nullable NSDictionary *)position error:(NSError **)error;
- (BOOL)updateSection:(NSString *)identifier list:(NSString *)listID changes:(NSDictionary *)changes error:(NSError **)error;
- (BOOL)deleteSection:(NSString *)identifier list:(NSString *)listID error:(NSError **)error;
- (nullable NSString *)createSmartList:(NSString *)name changes:(NSDictionary *)changes error:(NSError **)error;
- (BOOL)updateSmartList:(NSString *)identifier changes:(NSDictionary *)changes error:(NSError **)error;
- (BOOL)deleteSmartList:(NSString *)identifier error:(NSError **)error;
- (nullable NSString *)createTemplate:(NSString *)name list:(NSString *)listID includeCompleted:(BOOL)completed error:(NSError **)error;
- (nullable NSString *)useTemplate:(NSString *)identifier name:(nullable NSString *)name error:(NSError **)error;
- (BOOL)deleteTemplate:(NSString *)identifier error:(NSError **)error;
- (BOOL)validateTag:(NSString *)name error:(NSError **)error;
- (nullable NSArray<NSString *> *)replaceTag:(NSString *)name replacement:(nullable NSString *)replacement error:(NSError **)error;
@end
NS_ASSUME_NONNULL_END
