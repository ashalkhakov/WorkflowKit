#import <Foundation/Foundation.h>

@class WFProcessDefinition;

/* In a finding: the WFTraceSteps of an instance that shows it. */
extern NSString * const WFSoundnessTraceKey;

/*
 * Whether a process is sound, as workflow soundness has it (El-Saber and
 * Boronat, BM-FA 2014, Definition 6; Kräuter et al., LMCS 2024, for
 * safeness), found by exploring every state its tokens can reach. Each
 * scope -- the process, each subprocess -- is explored on its own; a
 * subprocess, a call activity and a multi-instance or looping activity is
 * one step in the scope it is in. Data is left out: a decision may take
 * any of its flows (an inclusive one any of them together), a condition on
 * a flow may hold or not, and any of an event-based gateway's events may
 * come. A sound scope has:
 *
 * - the option to complete: from every state it reaches, it can still
 *   end, every token gone -- it neither gets stuck (a parallel join
 *   waiting for a flow no token can come down) nor loops for ever;
 * - proper completion: no end event is reached twice in one instance;
 * - safeness: never two tokens on one flow at once, which is how an
 *   exclusive merge after a parallel split shows (lack of
 *   synchronisation);
 * - no dead elements: every element can run in some instance.
 *
 * An activity's interrupting boundary event may fire instead of the
 * activity completing, a non-interrupting one once beside it. An end
 * event that is terminate, error or cancel ends its scope's other tokens.
 * Inclusive and complex joins fire, as the engine's do, once no token can
 * still come down a flow they wait for. Event subprocesses and
 * compensation handlers stand apart and are explored as scopes of their
 * own.
 *
 * The processes of a collaboration that message flows join are explored
 * together, the messages between them with them: a send puts a message on
 * each of its message flows; a receive task, a message catch or boundary
 * event waits for one to come and takes it; a message start event starts
 * its process when one comes, once; and an event-based gateway goes on to
 * a message it waits for only once it has come. Their findings add a
 * receiver waiting for ever for a message that is not sent, and a message
 * sent but never received. Each finding is an error naming its element, its message beginning
 * with the element's id, with an example of how it comes about: in the
 * message, the elements that run; under WFSoundnessTraceKey, each state
 * on the way (WFTraceStep), for replaying it.
 */
@interface WFSoundnessChecker : NSObject
+ (NSArray<NSError *> *)findingsOn:(WFProcessDefinition *)definition;
/* The processes of one file: those message flows join explored together,
 * the others each alone. */
+ (NSArray<NSError *> *)findingsOnProcesses:(NSArray<WFProcessDefinition *> *)definitions;
/* The most states explored in a scope before it is given up on. */
+ (NSUInteger)stateLimit;
@end
