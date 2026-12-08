#import <Foundation/Foundation.h>

@class WFProcessDefinition;
@class WFTraceStep;

/* In a finding: the WFTraceSteps of an instance that shows it. */
extern NSString * const WFSoundnessTraceKey;

/*
 * Whether a process is sound, as workflow soundness has it (El-Saber and
 * Boronat, BM-FA 2014, Definition 6; Kräuter et al., LMCS 2024, for
 * safeness), found by exploring every state its tokens can reach. Data is
 * left out: a decision may take any of its flows (an inclusive one any of
 * them together), a condition on a flow may hold or not, and any of an
 * event-based gateway's events may come. A sound process has:
 *
 * - the option to complete: from every state it reaches, it can still
 *   end, every token gone -- it neither gets stuck (a parallel join
 *   waiting for a flow no token can come down) nor loops for ever;
 * - proper completion: no end event is reached twice in one run of its
 *   scope;
 * - safeness: never two tokens on one flow at once, which is how an
 *   exclusive merge after a parallel split shows (lack of
 *   synchronisation);
 * - no dead elements: every element can run in some instance.
 *
 * Subprocesses are scopes inside the process, explored with it: entered,
 * a subprocess begins inside; it completes once nothing runs inside it,
 * and a loop or sequential multi-instance one may then run again. An
 * interrupting boundary event ends what runs inside its activity, a
 * non-interrupting one fires once beside it. An event subprocess starts
 * while its scope runs: once beside it, or instead of what runs there. An
 * error end event is caught by the nearest scope out from it with an
 * error event subprocess, or with an error boundary event; with none, it
 * ends as a plain end event does. An error boundary event or event
 * subprocess may also come from what runs code inside -- a service,
 * script, send or business rule task, a call activity -- and a cancel
 * boundary event only from a cancel end event. A terminate end event ends
 * its scope's other tokens. Inclusive and complex joins fire, as the
 * engine's do, once no token can still come down a flow they wait for. A
 * call activity, and a parallel multi-instance or ad-hoc subprocess, is
 * one step; the inside of a parallel multi-instance subprocess, and the
 * subprocesses in an ad-hoc one, are explored on their own. Compensation
 * handlers stand apart.
 *
 * The processes of a collaboration that message flows join are explored
 * together, the messages between them with them: a send puts a message on
 * each of its message flows; a receive task, a message catch or boundary
 * event waits for one to come and takes it; a message start event starts
 * its process when one comes, once, and only while no instance of it runs
 * -- of several, the first message to come; and an event-based gateway
 * goes on to a message it waits for only once it has come. A run ends
 * once no token is left and no message can start a process. Their findings add a
 * receiver waiting for ever for a message that is not sent, and a message
 * sent but never received. Two messages waiting on one flow are counted;
 * where more can wait, that is said, and what follows is not checked.
 *
 * Each finding is an error naming its element, its message beginning with
 * the element's id, with an example of how it comes about: in the
 * message, the elements that run; under WFSoundnessTraceKey, each state
 * on the way (WFTraceStep), for replaying it.
 */
@interface WFSoundnessChecker : NSObject
+ (NSArray<NSError *> *)findingsOn:(WFProcessDefinition *)definition;
/* The processes of one file: those message flows join explored together,
 * the others each alone. */
+ (NSArray<NSError *> *)findingsOnProcesses:(NSArray<WFProcessDefinition *> *)definitions;
/* A custom property: see +[WFDeploymentChecker traceToTokens:inResource:error:]. The
 * processes given are those the tokens may be in. */
+ (NSArray<WFTraceStep *> *)traceToTokens:(NSDictionary<NSString *, NSNumber *> *)tokens
                              inProcesses:(NSArray<WFProcessDefinition *> *)definitions
                                    error:(NSError **)error;
/* The most states explored in a scope before it is given up on. */
+ (NSUInteger)stateLimit;
@end
