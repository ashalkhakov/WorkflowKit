#import "WDTasksWindowController.h"
#import "WDEntities.h"
#import "WDForm.h"
#import "WDFormWindowController.h"
#import "WDInterface.h"
#import "WDSession.h"

/* The Show pop-up's items, by tag. */
enum { WDShowAll = 0, WDShowMine = 1, WDShowUnassigned = 2 };

@implementation WDTasksWindowController
{
	WDSession *_session;
	NSString *_userId;
	NSString *_userName;
	NSMutableArray *_forms;
	NSUInteger _loading;
}

- (instancetype)initWithSession:(WDSession *)session userId:(NSString *)userId userName:(NSString *)userName
{
	if ((self = [super initWithWindowNibName:@"TasksWindow"])) {
		_session = session;
		_userId = [userId copy];
		_userName = [userName copy];
		_forms = [NSMutableArray array];
		_status = @"";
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
	[[self window] setTitle:[NSString stringWithFormat:@"Tasks — %@", _userName ?: [[_session serviceURL] host]]];
	[self.tasks setSortDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"createdAt" ascending:NO] ]];
	[self.definitions setSortDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"name" ascending:YES
	                                                                        selector:@selector(caseInsensitiveCompare:)] ]];
	/* Mine needs to know who that is: the ID token says, where there was
	 * a sign-in. */
	[[self.showPopUp itemAtIndex:WDShowMine] setEnabled:_userId != nil];
	[self.showPopUp setAutoenablesItems:NO];
	/* GNUstep's search field does not send its action per keystroke. */
	[self.searchField setDelegate:(id)self];
	[self.tableView setDelegate:self];
	WDFormatDateColumns(self.tableView);
	[self refresh:self];
}

- (void)controlTextDidChange:(NSNotification *)notification
{
	if ([notification object] == self.searchField) {
		[self filterChanged:self.searchField];
	}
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

- (IBAction)refresh:(id)sender
{
	[self setLoading:YES];
	[WDTask allIn:_session completion:^(NSArray *objects, NSError *error) {
		[self setLoading:NO];
		if (objects == nil) {
			self.status = @"";
			WDAlert([self window], @"Could not read the tasks.", error);
			return;
		}
		[self.tasks setContent:objects];
		[self.tasks rearrangeObjects];
		[self selectionDidChange];
	}];
}

- (IBAction)filterChanged:(id)sender
{
	NSMutableArray *conditions = [NSMutableArray array];
	switch ([[self.showPopUp selectedItem] tag]) {
	case WDShowMine:
		if (_userId != nil) {
			[conditions addObject:[NSPredicate predicateWithFormat:@"assignee == %@", _userId]];
		}
		break;
	case WDShowUnassigned:
		[conditions addObject:[NSPredicate predicateWithFormat:@"assignee == nil"]];
		break;
	}
	NSString *needle = [[self.searchField stringValue]
		stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
	if ([needle length] > 0) {
		[conditions addObject:[NSPredicate predicateWithFormat:
			@"name CONTAINS[cd] %@ OR processInstance.businessKey CONTAINS[cd] %@", needle, needle]];
	}
	[self.tasks setFilterPredicate:[conditions count] > 0
		? [NSCompoundPredicate andPredicateWithSubpredicates:conditions] : nil];
	/* A new filter rearranges by itself on macOS, not everywhere. */
	[self.tasks rearrangeObjects];
	[self selectionDidChange];
}

- (WDTask *)selectedTask
{
	return [[self.tasks selectedObjects] firstObject];
}

- (void)selectionDidChange
{
	WDTask *task = [self selectedTask];
	self.canOpen = task != nil;
	self.canClaim = task != nil && !task.isClaimed;
	self.canUnclaim = task.isClaimed;
	NSUInteger shown = [[self.tasks arrangedObjects] count], all = [[self.tasks content] count];
	self.status = shown == all ? [NSString stringWithFormat:@"%lu tasks", (unsigned long)all]
	                           : [NSString stringWithFormat:@"%lu of %lu tasks", (unsigned long)shown, (unsigned long)all];
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification
{
	if ([notification object] == self.tableView) {
		[self selectionDidChange];
	}
}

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

- (IBAction)claim:(id)sender
{
	[[self selectedTask] claimIn:_session done:[self doneOr:@"Could not claim the task."]];
}

- (IBAction)unclaim:(id)sender
{
	[[self selectedTask] unclaimIn:_session done:[self doneOr:@"Could not give the task back."]];
}

#pragma mark Forms

- (void)showForm:(WDFormWindowController *)form
{
	[_forms addObject:form];
	form.closed = ^(WDFormWindowController *closed) {
		[self->_forms removeObject:closed];
	};
	[form showWindow:self];
}

- (IBAction)openTask:(id)sender
{
	WDTask *task = [self selectedTask];
	if (task == nil) {
		return;
	}
	NSString *name = task.displayName;
	[self setLoading:YES];
	[task formIn:_session completion:^(WDForm *form, NSError *error) {
		[self setLoading:NO];
		if (error != nil) {
			WDAlert([self window], @"Could not open the task.", error);
			return;
		}
		if (form == nil) {
			[self completeWithoutForm:task name:name];
			return;
		}
		[self open:form title:name submitTitle:@"Complete" submitter:^(NSString *instance, void (^done)(NSError *)) {
			[task submitForm:instance in:self->_session done:done];
		}];
	}];
}

- (void)open:(WDForm *)form title:(NSString *)title submitTitle:(NSString *)submitTitle
   submitter:(WDFormSubmitter)submitter
{
	NSError *error = nil;
	NSString *document = [form documentToShow:&error];
	if (document == nil) {
		WDAlert([self window], @"The form cannot be shown.", error);
		return;
	}
	[self showForm:[[WDFormWindowController alloc] initWithTitle:title document:document baseURL:[_session serviceURL]
	                                                submitTitle:submitTitle submitter:submitter]];
}

/* A task without a form is done when the user says so. */
- (void)completeWithoutForm:(WDTask *)task name:(NSString *)name
{
	NSAlert *alert = [[NSAlert alloc] init];
	[alert setMessageText:[NSString stringWithFormat:@"Complete “%@”?", name ?: @"the task"]];
	[alert setInformativeText:@"The task has no form. Completing it lets the process go on."];
	[alert addButtonWithTitle:@"Complete"];
	[alert addButtonWithTitle:@"Cancel"];
	[alert beginSheetModalForWindow:[self window] completionHandler:^(NSModalResponse response) {
		if (response == NSAlertFirstButtonReturn) {
			[task completeIn:self->_session done:[self doneOr:@"Could not complete the task."]];
		}
	}];
}

#pragma mark Starting a process

- (IBAction)startProcess:(id)sender
{
	[self setLoading:YES];
	[WDDefinition allIn:_session completion:^(NSArray *objects, NSError *error) {
		[self setLoading:NO];
		if (objects == nil) {
			WDAlert([self window], @"Could not read the processes.", error);
			return;
		}
		[self.definitions setContent:[WDDefinition latestOf:objects]];
		[self.definitions rearrangeObjects];
		self.businessKey = @"";
		[[self window] beginSheet:self.startSheet completionHandler:nil];
	}];
}

/* NSApp's, not the window's: GNUstep runs a window's sheet modally, and
 * only NSApp ends it. */
- (void)endStartSheet
{
	[NSApp endSheet:self.startSheet];
	[self.startSheet orderOut:self];
}

- (IBAction)cancelStart:(id)sender
{
	[self endStartSheet];
}

- (IBAction)startSelectedDefinition:(id)sender
{
	WDDefinition *definition = [[self.definitions selectedObjects] firstObject];
	if (definition == nil) {
		NSBeep();
		return;
	}
	[self.startSheet makeFirstResponder:nil];
	[self endStartSheet];
	NSString *businessKey = [self.businessKey length] > 0 ? self.businessKey : nil;
	WDSession *session = _session;
	[self setLoading:YES];
	[definition startFormIn:session completion:^(WDForm *form, NSError *error) {
		[self setLoading:NO];
		if (error != nil) {
			WDAlert([self window], @"Could not start the process.", error);
			return;
		}
		if (form == nil) {
			[definition startIn:session businessKey:businessKey formInstance:nil
			               done:[self doneOr:@"Could not start the process."]];
			return;
		}
		[self open:form title:definition.displayName submitTitle:@"Start"
		 submitter:^(NSString *instance, void (^done)(NSError *)) {
			[definition startIn:session businessKey:businessKey formInstance:instance done:done];
		}];
	}];
}

@end
