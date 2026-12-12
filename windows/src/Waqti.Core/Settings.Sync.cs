using System;
using System.Collections.Generic;

namespace Waqti.Core;

/// <summary>«المزامنة مع الآيفون» through a folder (the Mac keeps these in UserDefaults: sync.folderPath, sync.lastSync,
/// sync.baseTasks, sync.baseSessions, tasksDeletedIDs, sessionsDeletedIDs, tasksLastLocalChange, sessionsLastLocalChange).</summary>
public sealed partial class Settings
{
    public string? SyncFolderPath { get; set; }
    public DateTime? SyncLastSync { get; set; }
    /// <summary>Fingerprint of each item as it was in the folder after the last sync (id → sha256).</summary>
    public Dictionary<string, string> SyncBaseTasks { get; set; } = new();
    public Dictionary<string, string> SyncBaseSessions { get; set; } = new();
    public List<string> TasksDeletedIds { get; set; } = new();
    public List<string> SessionsDeletedIds { get; set; } = new();
    public DateTime? TasksLastLocalChange { get; set; }
    public DateTime? SessionsLastLocalChange { get; set; }
    /// <summary>The last version whose «ما الجديد» was handled (Mac: updates.lastSeenVersion).</summary>
    public string? UpdatesLastSeenVersion { get; set; }
}
