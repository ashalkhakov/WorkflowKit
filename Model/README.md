# The store's model

`WorkflowKit.xcdatamodeld` holds every version of the store's Core Data
model; `.xccurrentversion` names the current one. Both Xcode's momc and
FreeCoreData's compile all of them into `WorkflowKit.momd`, and the
entities' classes are generated from the current one.

A store written by an older version is migrated when the engine opens it
(`WFStore`): a SQLite file is rewritten from the version that wrote it,
with the mapping Core Data infers, and FreeCoreData's PostgreSQL and MySQL
stores alter their schema in place. So a change to the model that a
released engine has used is a new version, never an edit of an old one:

1. In Xcode, Editor ▸ Add Model Version, based on the current one, named
   `WorkflowKit N` (a version's file name may have spaces), make it
   current, and set its Version Identifier to `N`: the engine orders the
   versions by it. Or by hand: copy the current `.xcdatamodel` directory to the
   new name, set `userDefinedModelVersionIdentifier` to `N` in its
   `contents`, and name it in `.xccurrentversion`.
2. Change only the new version, and keep to what both kinds of migration
   handle: entities and attributes added or removed, optional attributes
   and relationships added, renames given a `renamingIdentifier`, and
   attribute types widened. A change outside that needs a mapping model
   and is not supported.
3. Run `python3 .tools/genxcodeproj.py`, and extend `Tests/WFStoreMigrationTests.inc`
   with a store written by the version before and what the new one adds.

| Version | Adds |
|---|---|
| 1 | the model as first released |
| 2 | event scopes: `WFExecution.eventScopes`/`eventScopeParent`, `WFEventSubscription.configuration` |
| 3 | version tags: `WFDefinitionRecord.versionTag` |
