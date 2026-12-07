#import "WDOperationsWindowController.h"
#import "WDDiagramView.h"
#import "WDEntities.h"
#import "WDInterface.h"
#import "WDSession.h"
#import "WKDModel.h"
#import "WKDEditor.h"

static NSSortDescriptor *
WDSort(NSString *key, BOOL ascending)
{
	return [NSSortDescriptor sortDescriptorWithKey:key ascending:ascending];
}

@implementation WDOperationsWindowController
{
	WDSession *_session;
	NSUInteger _loading;
	/* Which selection the lists below a table were read for: an answer
	 * for an older one is dropped. */
	NSUInteger _instancesRead;
	NSUInteger _detailsRead;
	NSUInteger _marksRead;
	/* The Show menu's choice: 0 running, 1 finished, 2 all. */
	NSInteger _instanceFilter;
	/* Each definition's diagram, by its id, once read; and the
	 * document each was read from, which its shapes need kept. */
	NSMutableDictionary<NSString *, WKDModel *> *_diagrams;
	NSMutableDictionary<NSString *, NSXMLDocument *> *_documents;
}

- (instancetype)initWithSession:(WDSession *)session
{
	if ((self = [super initWithWindowNibName:@"OperationsWindow"])) {
		_session = session;
		_status = @"";
		_diagrams = [NSMutableDictionary dictionary];
		_documents = [NSMutableDictionary dictionary];
		[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(sessionDidChange:)
		                                             name:WDSessionDidChangeNotification object:session];
	}
	return self;
}

- (void)dealloc
{
	[[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)windowDidLoad
{
	[super windowDidLoad];
	[[self window] setTitle:[NSString stringWithFormat:@"Operations — %@", [[_session serviceURL] host]]];
	[self.definitions setSortDescriptors:@[ WDSort(@"key", YES), WDSort(@"version", NO) ]];
	[self.instances setSortDescriptors:@[ WDSort(@"businessKey", YES), WDSort(@"executionId", YES) ]];
	[self.variables setSortDescriptors:@[ WDSort(@"name", YES) ]];
	[self.activities setSortDescriptors:@[ WDSort(@"startTime", YES) ]];
	[self.incidents setSortDescriptors:@[ WDSort(@"createdAt", NO) ]];
	[self.jobs setSortDescriptors:@[ WDSort(@"dueDate", YES) ]];
	for (NSTableView *table in @[ self.definitionsTable, self.instancesTable, self.jobsTable, self.incidentsTable ]) {
		[table setDelegate:self];
	}
	/* Every table's, those in the tabs too. */
	NSMutableArray *views = [NSMutableArray arrayWithObject:[[self window] contentView]];
	while ([views count] > 0) {
		NSView *view = [views lastObject];
		[views removeLastObject];
		if ([view isKindOfClass:[NSTableView class]]) {
			WDFormatDateColumns((NSTableView *)view);
		} else if ([view isKindOfClass:[NSTabView class]]) {
			for (NSTabViewItem *item in [(NSTabView *)view tabViewItems]) {
				[views addObject:[item view]];
			}
		}
		[views addObjectsFromArray:[view subviews]];
	}
	__weak WDOperationsWindowController *weakSelf = self;
	self.diagramView.clicked = ^(NSString *activityId) {
		[weakSelf describeActivity:activityId];
	};
	[self refresh:self];
}

- (void)sessionDidChange:(NSNotification *)notification
{
	[self refresh:self];
}

- (void)setLoading:(BOOL)loading
{
	_loading = loading ? _loading + 1 : _loading - 1;
	/* Hidden by hand: GNUstep shows a stopped indicator regardless. */
	[self.progress setHidden:_loading == 0];
	if (_loading > 0) {
		[self.progress startAnimation:self];
	} else {
		[self.progress stopAnimation:self];
	}
}

/* The rows read, into the controller; why they could not be, in the
 * status line. */
- (BOOL)show:(NSArray *)rows in:(NSArrayController *)controller error:(NSError *)error what:(NSString *)what
{
	if (rows == nil) {
		self.status = [NSString stringWithFormat:@"Could not read %@: %@", what, [error localizedDescription]];
	}
	[controller setContent:rows ?: @[]];
	[controller rearrangeObjects];
	return rows != nil;
}

- (IBAction)refresh:(id)sender
{
	self.status = @"";
	[_diagrams removeAllObjects];
	[_documents removeAllObjects];
	[self setLoading:YES];
	[WDDefinition allIn:_session completion:^(NSArray *rows, NSError *error) {
		[self setLoading:NO];
		[self show:rows in:self.definitions error:error what:@"the process definitions"];
		[self selectFirstOf:self.definitions];
		[self definitionSelectionDidChange];
	}];
}

- (id)selectedOf:(NSArrayController *)controller
{
	return [[controller selectedObjects] firstObject];
}

/* The first row, when none is: AppKit's controllers pick it themselves,
 * gnustep-gui's do not. */
- (void)selectFirstOf:(NSArrayController *)controller
{
	if ([[controller selectionIndexes] count] == 0 && [[controller arrangedObjects] count] > 0) {
		[controller setSelectionIndex:0];
	}
}

- (void)definitionSelectionDidChange
{
	WDDefinition *definition = [self selectedOf:self.definitions];
	self.definitionSelected = definition != nil;
	[self showDiagramOf:definition];
	NSUInteger read = ++_instancesRead;
	if (definition == nil) {
		[self.instances setContent:@[]];
		[self instanceSelectionDidChange];
		return;
	}
	[self setLoading:YES];
	[definition instancesIn:_session shown:_instanceFilter completion:^(NSArray *rows, NSError *error) {
		[self setLoading:NO];
		if (read != self->_instancesRead) {
			return;
		}
		[self show:rows in:self.instances error:error what:@"the instances"];
		[self selectFirstOf:self.instances];
		[self instanceSelectionDidChange];
	}];
}

- (IBAction)instanceFilterChanged:(id)sender
{
	_instanceFilter = [[sender selectedItem] tag];
	/* Running ones by business key; finished ones the latest first. */
	[self.instances setSortDescriptors:_instanceFilter == WDInstancesRunning
		? @[ WDSort(@"businessKey", YES), WDSort(@"executionId", YES) ]
		: @[ WDSort(@"startTime", NO), WDSort(@"businessKey", YES) ]];
	[self definitionSelectionDidChange];
}

- (void)instanceSelectionDidChange
{
	id<WDInstance> instance = [self selectedOf:self.instances];
	self.instanceSelected = instance != nil;
	self.incidentRetryable = NO;
	self.instanceRunning = instance.isRunning;
	NSUInteger read = ++_detailsRead;
	NSArray *lists = @[ self.variables, self.activities, self.incidents, self.jobs ];
	if (instance == nil) {
		for (NSArrayController *list in lists) {
			[list setContent:@[]];
		}
		[self jobSelectionDidChange];
		[self markDiagram];
		return;
	}
	[self setLoading:YES];
	[instance detailsIn:_session completion:^(WDInstanceDetails *details) {
		[self setLoading:NO];
		if (read != self->_detailsRead) {
			return;
		}
		NSArray *rows = @[ details.variables, details.activities, details.incidents, details.jobs ];
		for (NSUInteger i = 0; i < [lists count]; i++) {
			[[lists objectAtIndex:i] setContent:[rows objectAtIndex:i]];
			[[lists objectAtIndex:i] rearrangeObjects];
		}
		if (details.unread != nil) {
			self.status = [NSString stringWithFormat:@"Could not read the instance's %@: %@", details.unread,
				[details.error localizedDescription]];
		}
		[self jobSelectionDidChange];
		[self markDiagram];
	}];
}

#pragma mark The diagram

/* The definition's diagram: read once through its Bpmn operation, laid
 * out as the designer lays out a file without one. */
- (void)showDiagramOf:(WDDefinition *)definition
{
	NSString *definitionId = [definition valueForKey:@"definitionId"];
	WKDModel *known = definitionId != nil ? [_diagrams objectForKey:definitionId] : nil;
	if (definition == nil || known != nil) {
		self.diagramView.placeholder = definition == nil ? @"No process selected." : nil;
		self.diagramView.model = known;
		[self markDiagram];
		return;
	}
	self.diagramView.model = nil;
	self.diagramView.placeholder = @"Reading the diagram…";
	[self setLoading:YES];
	[definition bpmnIn:_session completion:^(NSXMLDocument *document, NSError *error) {
		[self setLoading:NO];
		if (document == nil) {
			self.diagramView.placeholder = [NSString stringWithFormat:@"Could not read the diagram: %@",
				[error localizedDescription]];
			[self.diagramView setNeedsDisplay:YES];
			return;
		}
		WKDEditor *editor = [[WKDEditor alloc] initWithDocument:document undoManager:nil];
		[editor completeDiagram];
		[self->_documents setObject:editor.document forKey:definitionId];
		[self->_diagrams setObject:editor.model forKey:definitionId];
		if ([[[self selectedOf:self.definitions] valueForKey:@"definitionId"] isEqual:definitionId]) {
			self.diagramView.placeholder = nil;
			self.diagramView.model = editor.model;
			[self markDiagram];
		}
	}];
}

- (void)setShowsAllInstances:(BOOL)showsAllInstances
{
	_showsAllInstances = showsAllInstances;
	[self markDiagram];
}

/* Where the instance selected is on the diagram, from the activities and
 * incidents read for it; or, showing all, where every running instance of
 * the definition is, read for them. */
- (void)markDiagram
{
	NSUInteger read = ++_marksRead;
	if (!self.showsAllInstances) {
		[self mark:[WDMarks marksOfActivities:[self.activities arrangedObjects]
		                            incidents:[self.incidents arrangedObjects]]];
		return;
	}
	WDDefinition *definition = [self selectedOf:self.definitions];
	if (definition == nil) {
		[self mark:nil];
		return;
	}
	[self setLoading:YES];
	[definition marksOfRunningIn:_session completion:^(WDMarks *marks, NSError *error) {
		[self setLoading:NO];
		if (read != self->_marksRead) {
			return;
		}
		if (error != nil) {
			self.status = [NSString stringWithFormat:@"Could not read where the instances are: %@",
				[error localizedDescription]];
		}
		[self mark:marks];
	}];
}

- (void)mark:(WDMarks *)marks
{
	[self.diagramView setActive:marks.active finished:marks.finished incidents:marks.incidents];
}

/* What the diagram shows of the activity clicked, in the status line. */
- (void)describeActivity:(NSString *)activityId
{
	WKDNode *shape = [self.diagramView.model nodeWithId:activityId];
	if (shape == nil) {
		self.status = @"";
		return;
	}
	NSString *name = [shape.name length] > 0 ? shape.name : shape.elementId;
	NSMutableArray *parts = [NSMutableArray array];
	NSUInteger tokens = [self.diagramView.active countForObject:activityId];
	if (tokens > 0) {
		[parts addObject:self.showsAllInstances
			? [NSString stringWithFormat:@"%lu instance%@ here now", (unsigned long)tokens, tokens == 1 ? @"" : @"s"]
			: @"the instance is here now"];
	} else if ([self.diagramView.finished containsObject:activityId]) {
		[parts addObject:@"done"];
	}
	NSUInteger incidents = [self.diagramView.incidents countForObject:activityId];
	if (incidents > 0) {
		[parts addObject:[NSString stringWithFormat:@"%lu incident%@", (unsigned long)incidents, incidents == 1 ? @"" : @"s"]];
	}
	self.status = [parts count] > 0 ? [NSString stringWithFormat:@"%@: %@", name, [parts componentsJoinedByString:@", "]]
	                                : name;
}

- (void)jobSelectionDidChange
{
	self.jobSelected = [self selectedOf:self.jobs] != nil;
}

- (void)incidentSelectionDidChange
{
	self.incidentRetryable = [[self selectedOf:self.incidents] isRetryable];
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification
{
	id table = [notification object];
	if (table == self.definitionsTable) {
		[self definitionSelectionDidChange];
	} else if (table == self.instancesTable) {
		[self instanceSelectionDidChange];
	} else if (table == self.jobsTable) {
		[self jobSelectionDidChange];
	} else if (table == self.incidentsTable) {
		[self incidentSelectionDidChange];
	}
}

#pragma mark Actions

/* What the row did, or why it could not, told as the failure. */
- (WDDone)doneOr:(NSString *)failure
{
	[self setLoading:YES];
	return ^(NSError *error) {
		[self setLoading:NO];
		if (error != nil) {
			WDAlert([self window], failure, error);
		}
	};
}

- (IBAction)suspendDefinition:(id)sender
{
	[[self selectedOf:self.definitions] suspendIn:_session done:[self doneOr:@"Could not suspend the process definition."]];
}

- (IBAction)activateDefinition:(id)sender
{
	[[self selectedOf:self.definitions] activateIn:_session done:[self doneOr:@"Could not resume the process definition."]];
}

/* The running instance selected's execution, or why there is none. */
- (void)withSelectedExecution:(NSString *)failure then:(void (^)(WDExecution *execution))then
{
	id<WDInstance> instance = [self selectedOf:self.instances];
	if (!instance.isRunning) {
		return;
	}
	[self setLoading:YES];
	[instance executionIn:_session completion:^(WDExecution *execution, NSError *error) {
		[self setLoading:NO];
		if (execution == nil) {
			WDAlert([self window], failure, error);
			return;
		}
		then(execution);
	}];
}

- (IBAction)suspendInstance:(id)sender
{
	NSString *failure = @"Could not suspend the process instance.";
	[self withSelectedExecution:failure then:^(WDExecution *execution) {
		[execution suspendIn:self->_session done:[self doneOr:failure]];
	}];
}

- (IBAction)activateInstance:(id)sender
{
	NSString *failure = @"Could not resume the process instance.";
	[self withSelectedExecution:failure then:^(WDExecution *execution) {
		[execution activateIn:self->_session done:[self doneOr:failure]];
	}];
}

- (IBAction)cancelInstance:(id)sender
{
	id<WDInstance> instance = [self selectedOf:self.instances];
	if (instance == nil) {
		return;
	}
	NSAlert *alert = [[NSAlert alloc] init];
	[alert setMessageText:[NSString stringWithFormat:@"Cancel the process instance %@?", instance.displayName]];
	[alert setInformativeText:@"It stops where it is, and its tasks and jobs go with it."];
	[alert addButtonWithTitle:@"Cancel Instance"];
	[alert addButtonWithTitle:@"Keep Running"];
	[alert beginSheetModalForWindow:[self window] completionHandler:^(NSModalResponse response) {
		if (response != NSAlertFirstButtonReturn) {
			return;
		}
		NSString *failure = @"Could not cancel the process instance.";
		[self withSelectedExecution:failure then:^(WDExecution *execution) {
			[execution cancelIn:self->_session reason:@"Cancelled in WorkflowDesk" done:[self doneOr:failure]];
		}];
	}];
}

- (IBAction)retryJob:(id)sender
{
	[[self selectedOf:self.jobs] retryIn:_session done:[self doneOr:@"Could not retry the job."]];
}

- (IBAction)retryIncident:(id)sender
{
	WDIncident *incident = [self selectedOf:self.incidents];
	if (!incident.isRetryable) {
		return;
	}
	[self setLoading:YES];
	[incident retryIn:_session done:^(NSError *error) {
		[self setLoading:NO];
		if (error != nil) {
			WDAlert([self window], @"Could not retry what failed.", error);
			return;
		}
		/* Resolved: the instance read again, its incidents too. */
		[self instanceSelectionDidChange];
	}];
}

- (IBAction)deploy:(id)sender
{
	NSOpenPanel *panel = [NSOpenPanel openPanel];
	[panel setAllowsMultipleSelection:YES];
	[panel setCanChooseDirectories:NO];
	[panel setAllowedFileTypes:@[ @"bpmn", @"dmn", @"xhtml", @"xml", @"form" ]];
	[panel setMessage:@"Choose the BPMN, DMN and form files to deploy together."];
	if ([panel runModal] != NSModalResponseOK) {
		return;
	}
	NSMutableDictionary *resources = [NSMutableDictionary dictionary];
	for (NSURL *url in [panel URLs]) {
		NSError *error = nil;
		NSString *text = [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:&error];
		if (text == nil) {
			WDAlert([self window], [NSString stringWithFormat:@"Could not read %@.", [url lastPathComponent]], error);
			return;
		}
		[resources setObject:text forKey:[url lastPathComponent]];
	}
	NSString *name = [[[[panel URLs] firstObject] lastPathComponent] stringByDeletingPathExtension];
	[self setLoading:YES];
	[WDDefinition deploy:resources named:name in:_session completion:^(id result, NSError *error) {
		[self setLoading:NO];
		if (error != nil) {
			WDAlert([self window], @"Could not deploy.", error);
			return;
		}
		self.status = [NSString stringWithFormat:@"Deployed %@.", result];
	}];
}

@end
