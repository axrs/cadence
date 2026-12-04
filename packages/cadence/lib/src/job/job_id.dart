/// The id of a job.
library;

/// The id of a job: the id of the effect that enqueued the job, or the id of the slot of a scheduled job.
///
/// The id does not change across attempts. The type is a view of the text, so each read of a `String` also works.
/// A `JobId` and the id of another kind of record are different types, so a call cannot mix them.
extension type const JobId(String value) implements String {}
