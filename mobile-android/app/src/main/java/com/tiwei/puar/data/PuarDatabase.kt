package com.tiwei.puar.data

import android.content.Context
import androidx.room.Dao
import androidx.room.Database
import androidx.room.Entity
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.PrimaryKey
import androidx.room.Query
import androidx.room.Room
import androidx.room.RoomDatabase
import androidx.room.Transaction
import com.tiwei.puar.protocol.PuarProtocol
import com.tiwei.puar.protocol.SyncClipEntry
import com.tiwei.puar.protocol.SyncDeskRecord
import com.tiwei.puar.protocol.SyncMediaRef
import com.tiwei.puar.protocol.SyncSnippet
import com.tiwei.puar.protocol.SyncSnippetGroup
import kotlinx.coroutines.flow.Flow
import kotlinx.serialization.encodeToString

/**
 * 待办与 Markdown 笔记本地 Room 元数据索引实体（正文同时落盘于 `NotesVault/notes/<id>.md`）。
 */
@Entity(tableName = "desk_records")
data class DeskRecordEntity(
    @PrimaryKey val id: String,
    val kind: String,
    val title: String,
    val body: String,
    val created: Long,
    val updated: Long,
    val deletedAt: Long?,
    val completed: Long?,
    val pinned: Boolean,
    val scheduled: Long?,
    val tagsJson: String,
    val noteIdsJson: String,
    val priority: Int,
    val sortOrder: Double?,
    val mediaRefsJson: String,
    /** 是否存在尚未同步到电脑端的本地改动。 */
    val dirty: Boolean = false,
) {
    fun toProtocolModel(): SyncDeskRecord = SyncDeskRecord(
        id = id,
        kind = kind,
        title = title,
        body = body,
        created = created,
        updated = updated,
        deletedAt = deletedAt,
        completed = completed,
        pinned = pinned,
        scheduled = scheduled,
        tags = runCatching { PuarProtocol.json.decodeFromString<List<String>>(tagsJson) }.getOrDefault(emptyList()),
        noteIDs = runCatching { PuarProtocol.json.decodeFromString<List<String>>(noteIdsJson) }.getOrDefault(emptyList()),
        priority = priority,
        sortOrder = sortOrder,
        mediaRefs = runCatching { PuarProtocol.json.decodeFromString<List<SyncMediaRef>>(mediaRefsJson) }.getOrDefault(emptyList()),
    )

    companion object {
        fun fromProtocolModel(record: SyncDeskRecord, dirty: Boolean): DeskRecordEntity = DeskRecordEntity(
            id = record.id,
            kind = record.kind,
            title = record.title,
            body = record.body,
            created = record.created,
            updated = record.updated,
            deletedAt = record.deletedAt,
            completed = record.completed,
            pinned = record.pinned,
            scheduled = record.scheduled,
            tagsJson = PuarProtocol.json.encodeToString(record.tags),
            noteIdsJson = PuarProtocol.json.encodeToString(record.noteIDs),
            priority = record.priority,
            sortOrder = record.sortOrder,
            mediaRefsJson = PuarProtocol.json.encodeToString(record.mediaRefs),
            dirty = dirty,
        )
    }
}

/**
 * 跨端剪贴板本地缓存实体（区分 `mac` 与 `phone` 来源）。
 */
@Entity(tableName = "clip_entries")
data class ClipEntryEntity(
    @PrimaryKey val id: String,
    val origin: String,
    val deviceName: String,
    val kind: String,
    val text: String?,
    val mediaId: String?,
    val mediaFileName: String?,
    val mediaSize: Long?,
    val mimeType: String,
    val thumbnailBase64: String?,
    val createdAt: Long,
) {
    fun toProtocolModel(): SyncClipEntry = SyncClipEntry(
        id = id,
        origin = origin,
        deviceName = deviceName,
        kind = kind,
        text = text,
        mediaId = mediaId,
        mediaFileName = mediaFileName,
        mediaSize = mediaSize,
        mimeType = mimeType,
        thumbnailBase64 = thumbnailBase64,
        createdAt = createdAt,
    )

    companion object {
        fun fromProtocolModel(entry: SyncClipEntry): ClipEntryEntity = ClipEntryEntity(
            id = entry.id,
            origin = entry.origin,
            deviceName = entry.deviceName,
            kind = entry.kind,
            text = entry.text,
            mediaId = entry.mediaId,
            mediaFileName = entry.mediaFileName,
            mediaSize = entry.mediaSize,
            mimeType = entry.mimeType,
            thumbnailBase64 = entry.thumbnailBase64,
            createdAt = entry.createdAt,
        )
    }
}

/** 电脑端同步到本地的常用片段分组实体。 */
@Entity(tableName = "snippet_groups")
data class SnippetGroupEntity(
    @PrimaryKey val id: String,
    val name: String,
    val position: Int,
) {
    fun toProtocolModel(): SyncSnippetGroup = SyncSnippetGroup(id = id, name = name, position = position)

    companion object {
        fun fromProtocolModel(group: SyncSnippetGroup): SnippetGroupEntity =
            SnippetGroupEntity(id = group.id, name = group.name, position = group.position)
    }
}

/** 电脑端同步到本地的常用片段条目实体。 */
@Entity(tableName = "snippets")
data class SnippetEntity(
    @PrimaryKey val id: String,
    val groupId: String,
    val groupName: String,
    val name: String,
    val text: String,
) {
    fun toProtocolModel(): SyncSnippet = SyncSnippet(
        id = id,
        groupId = groupId,
        groupName = groupName,
        name = name,
        text = text,
    )

    companion object {
        fun fromProtocolModel(snippet: SyncSnippet): SnippetEntity = SnippetEntity(
            id = snippet.id,
            groupId = snippet.groupId,
            groupName = snippet.groupName,
            name = snippet.name,
            text = snippet.text,
        )
    }
}

/** 文件双向快传完成历史记录实体。 */
@Entity(tableName = "transfer_history")
data class TransferHistoryEntity(
    @PrimaryKey val id: String,
    val fileName: String,
    val savedPath: String?,
    val sizeBytes: Long,
    val direction: String,
    val peerDeviceName: String,
    val completedAt: Long,
)

@Dao
interface DeskRecordDao {
    @Query("SELECT * FROM desk_records WHERE deletedAt IS NULL ORDER BY pinned DESC, updated DESC")
    fun observeActiveRecords(): Flow<List<DeskRecordEntity>>

    @Query("SELECT * FROM desk_records")
    suspend fun getAllIncludingDeleted(): List<DeskRecordEntity>

    @Query("SELECT * FROM desk_records WHERE id = :id LIMIT 1")
    suspend fun getById(id: String): DeskRecordEntity?

    @Query("SELECT * FROM desk_records WHERE dirty = 1 OR updated > :sinceMillis OR (deletedAt IS NOT NULL AND deletedAt > :sinceMillis)")
    suspend fun getChangedRecordsSince(sinceMillis: Long): List<DeskRecordEntity>

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun upsert(entity: DeskRecordEntity)

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun upsertAll(entities: List<DeskRecordEntity>)

    @Query("UPDATE desk_records SET dirty = 0 WHERE id IN (:ids)")
    suspend fun clearDirtyFlags(ids: List<String>)
}

@Dao
interface ClipEntryDao {
    @Query("SELECT * FROM clip_entries ORDER BY createdAt DESC")
    fun observeAllClips(): Flow<List<ClipEntryEntity>>

    @Query("SELECT * FROM clip_entries WHERE origin = :origin ORDER BY createdAt DESC")
    suspend fun getClipsByOrigin(origin: String): List<ClipEntryEntity>

    @Query("SELECT * FROM clip_entries ORDER BY createdAt DESC")
    suspend fun getAllClipsSnapshot(): List<ClipEntryEntity>

    @Query("SELECT * FROM clip_entries WHERE id = :id LIMIT 1")
    suspend fun getById(id: String): ClipEntryEntity?

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun upsertAll(items: List<ClipEntryEntity>)

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun upsert(item: ClipEntryEntity)

    @Query("DELETE FROM clip_entries WHERE id = :id")
    suspend fun deleteById(id: String)

    @Query("DELETE FROM clip_entries WHERE origin = :origin")
    suspend fun deleteByOrigin(origin: String)

    @Query("DELETE FROM clip_entries WHERE id IN (:ids)")
    suspend fun deleteByIds(ids: List<String>)

    @Transaction
    suspend fun replaceOriginClips(origin: String, items: List<ClipEntryEntity>) {
        deleteByOrigin(origin)
        if (items.isNotEmpty()) {
            upsertAll(items)
        }
    }
}

@Dao
interface SnippetDao {
    @Query("SELECT * FROM snippet_groups ORDER BY position ASC, name ASC")
    fun observeGroups(): Flow<List<SnippetGroupEntity>>

    @Query("SELECT * FROM snippets ORDER BY groupName ASC, name ASC")
    fun observeSnippets(): Flow<List<SnippetEntity>>

    @Query("SELECT * FROM snippets ORDER BY groupName ASC, name ASC")
    suspend fun getAllSnippetsSnapshot(): List<SnippetEntity>

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun insertGroups(groups: List<SnippetGroupEntity>)

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun insertSnippets(snippets: List<SnippetEntity>)

    @Query("DELETE FROM snippet_groups")
    suspend fun clearGroups()

    @Query("DELETE FROM snippets")
    suspend fun clearSnippets()

    @Transaction
    suspend fun replaceAll(groups: List<SnippetGroupEntity>, snippets: List<SnippetEntity>) {
        clearGroups()
        clearSnippets()
        if (groups.isNotEmpty()) insertGroups(groups)
        if (snippets.isNotEmpty()) insertSnippets(snippets)
    }
}

@Dao
interface TransferHistoryDao {
    @Query("SELECT * FROM transfer_history ORDER BY completedAt DESC LIMIT 100")
    fun observeRecentHistory(): Flow<List<TransferHistoryEntity>>

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun insert(record: TransferHistoryEntity)

    @Query("DELETE FROM transfer_history WHERE id = :id")
    suspend fun deleteById(id: String)

    @Query("DELETE FROM transfer_history")
    suspend fun clearAll()
}

/**
 * Puar Android 本地核心 Room 数据库。
 */
@Database(
    entities = [
        DeskRecordEntity::class,
        ClipEntryEntity::class,
        SnippetGroupEntity::class,
        SnippetEntity::class,
        TransferHistoryEntity::class,
    ],
    version = 1,
    exportSchema = false,
)
abstract class PuarDatabase : RoomDatabase() {
    abstract fun deskRecordDao(): DeskRecordDao
    abstract fun clipEntryDao(): ClipEntryDao
    abstract fun snippetDao(): SnippetDao
    abstract fun transferHistoryDao(): TransferHistoryDao

    companion object {
        @Volatile
        private var instance: PuarDatabase? = null

        fun getInstance(context: Context): PuarDatabase {
            return instance ?: synchronized(this) {
                instance ?: Room.databaseBuilder(
                    context.applicationContext,
                    PuarDatabase::class.java,
                    "puar_mobile_v2.db",
                ).fallbackToDestructiveMigration().build().also { instance = it }
            }
        }
    }
}
