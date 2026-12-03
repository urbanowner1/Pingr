import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:cryptography/cryptography.dart';
import 'package:cryptography/helpers.dart' show constantTimeBytesEquality;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' as mobile;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'models.dart';
import 'chat_store.dart';
import 'validation.dart';

class Store extends ChatStore {
  final Database db;
  final Directory root;
  Store._(this.db, this.root);

  static Future<Store> open() async {
    final root = await getApplicationSupportDirectory();
    if (Platform.isWindows) sqfliteFfiInit();
    return initialize(
      Platform.isWindows ? databaseFactoryFfi : mobile.databaseFactory,
      root,
    );
  }

  static Future<Store> initialize(
    DatabaseFactory factory,
    Directory root,
  ) async {
    await root.create(recursive: true);
    final db = await factory.openDatabase(
      p.join(root.path, 'pingr.sqlite'),
      options: OpenDatabaseOptions(
        version: 2,
        onUpgrade: (d, old, next) async {
          if (old < 2) await _upgrade(d);
        },
        onConfigure: (d) => d.execute('PRAGMA foreign_keys=ON'),
        onCreate: (d, _) async {
          for (final sql in [
            '''CREATE TABLE users(id INTEGER PRIMARY KEY,email TEXT NOT NULL COLLATE NOCASE UNIQUE,
          username TEXT NOT NULL COLLATE NOCASE UNIQUE,display_name TEXT NOT NULL,avatar_path TEXT NOT NULL,
          salt TEXT NOT NULL,verifier TEXT NOT NULL)''',
            '''CREATE TABLE chats(id INTEGER PRIMARY KEY,a INTEGER NOT NULL REFERENCES users(id),
          b INTEGER NOT NULL REFERENCES users(id),is_self INTEGER NOT NULL,
          CHECK(a<=b AND is_self=(a=b)), UNIQUE(a,b))''',
            '''CREATE TABLE messages(id INTEGER PRIMARY KEY,chat_id INTEGER NOT NULL REFERENCES chats(id),
          sender_id INTEGER NOT NULL REFERENCES users(id),text TEXT NOT NULL,media_path TEXT,
          timestamp INTEGER NOT NULL,is_read INTEGER NOT NULL,reply_id INTEGER REFERENCES messages(id))''',
            'CREATE INDEX message_order ON messages(chat_id,id)',
            '''CREATE TABLE reactions(message_id INTEGER REFERENCES messages(id),user_id INTEGER REFERENCES users(id),
          emoji TEXT NOT NULL,PRIMARY KEY(message_id,user_id))''',
            'CREATE TABLE preferences(user_id INTEGER PRIMARY KEY REFERENCES users(id),value TEXT NOT NULL)',
          ]) {
            await d.execute(sql);
          }
          await _upgrade(d);
        },
      ),
    );
    return Store._(db, root);
  }

  static Future<void> _upgrade(DatabaseExecutor d) async {
    await d.execute('ALTER TABLE messages ADD COLUMN edited_at INTEGER');
    await d.execute(
      'ALTER TABLE messages ADD COLUMN deleted INTEGER NOT NULL DEFAULT 0',
    );
    await d.execute(
      'ALTER TABLE messages ADD COLUMN pinned INTEGER NOT NULL DEFAULT 0',
    );
    await d.execute('ALTER TABLE messages ADD COLUMN reply_markup TEXT');
    await d.execute(
      'CREATE TABLE hidden_messages(message_id INTEGER REFERENCES messages(id), user_id INTEGER REFERENCES users(id), PRIMARY KEY(message_id,user_id))',
    );
  }

  Future<String> _hash(String password, List<int> salt) async {
    final key = await Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: 210000,
      bits: 256,
    ).deriveKey(secretKey: SecretKey(utf8.encode(password)), nonce: salt);
    return base64Encode(await key.extractBytes());
  }

  Future<User> register(
    String email,
    String password,
    String handle,
    String name,
    int avatar,
  ) async {
    email = email.trim().toLowerCase();
    handle = normalizedUsername(handle);
    final error =
        validateEmail(email) ??
        validateUsername(handle) ??
        validateDisplayName(name) ??
        validatePassword(password);
    if (error != null) throw FormatException(error);
    final random = Random.secure(), salt = List<int>.filled(16, 0);
    for (var i = 0; i < salt.length; i++) {
      salt[i] = random.nextInt(256);
    }
    final hash = await _hash(password, salt);
    try {
      return await db.transaction((tx) async {
        final row = {
          'email': email,
          'username': handle,
          'display_name': name.trim(),
          'avatar_path': 'preset/$avatar',
        };
        final id = await tx.insert('users', {
          ...row,
          'salt': base64Encode(salt),
          'verifier': hash,
        });
        await tx.insert('chats', {'a': id, 'b': id, 'is_self': 1});
        return User.from({...row, 'id': id});
      });
    } on DatabaseException catch (e) {
      if (e.isUniqueConstraintError())
        throw const FormatException('Email или @имя уже заняты');
      rethrow;
    }
  }

  Future<User> login(String email, String password) async {
    final rows = await db.query(
      'users',
      where: 'email=?',
      whereArgs: [email.trim()],
    );
    if (rows.isNotEmpty) {
      final row = rows.first;
      final hash = await _hash(password, base64Decode(row['salt'] as String));
      if (constantTimeBytesEquality.equals(
        base64Decode(hash),
        base64Decode(row['verifier'] as String),
      ))
        return User.from(row);
    }
    throw const FormatException('Проверьте email и пароль');
  }

  Future<List<User>> users() async => (await db.query(
    'users',
    columns: ['id', 'email', 'username', 'display_name', 'avatar_path'],
    orderBy: 'display_name',
  )).map(User.from).toList();

  Future<int> direct(int actor, int peer) => db.transaction((tx) async {
    final a = min(actor, peer), b = max(actor, peer);
    await tx.insert('chats', {
      'a': a,
      'b': b,
      'is_self': a == b ? 1 : 0,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    return (await tx.query(
          'chats',
          columns: ['id'],
          where: 'a=? AND b=?',
          whereArgs: [a, b],
        )).single['id']
        as int;
  });

  Future<List<Chat>> chats(int actor, String query) async {
    final rows = await db.rawQuery(
      '''SELECT c.id,c.is_self,
      CASE WHEN c.is_self=1 THEN 'Избранное' ELSE u.display_name END title,u.id peer_id,
      (SELECT count(*) FROM messages WHERE chat_id=c.id AND sender_id<>? AND is_read=0 AND deleted=0 AND NOT EXISTS(SELECT 1 FROM hidden_messages h WHERE h.message_id=messages.id AND h.user_id=$actor)) unread,
      (SELECT max(id) FROM messages WHERE chat_id=c.id AND deleted=0 AND NOT EXISTS(SELECT 1 FROM hidden_messages h WHERE h.message_id=messages.id AND h.user_id=$actor)) last_id,
      (SELECT coalesce(nullif(text,''),'Вложение') FROM messages WHERE chat_id=c.id AND deleted=0 AND NOT EXISTS(SELECT 1 FROM hidden_messages h WHERE h.message_id=messages.id AND h.user_id=$actor) ORDER BY id DESC LIMIT 1) preview
      FROM chats c JOIN users u ON u.id=CASE WHEN c.a=? THEN c.b ELSE c.a END
      WHERE c.a=? OR c.b=? ORDER BY c.is_self DESC,last_id DESC,c.id DESC''',
      [actor, actor, actor, actor],
    );
    final needle = query.trim().toLowerCase();
    final result = <Chat>[];
    for (final r in rows) {
      final chat = Chat.from(r);
      if (needle.isEmpty || chat.title.toLowerCase().contains(needle)) {
        result.add(chat);
        continue;
      }
      final texts = await db.query(
        'messages',
        columns: ['text'],
        where:
            'chat_id=? AND deleted=0 AND NOT EXISTS(SELECT 1 FROM hidden_messages h WHERE h.message_id=messages.id AND h.user_id=?)',
        whereArgs: [chat.id, actor],
        orderBy: 'id DESC',
      );
      for (final row in texts) {
        if ((row['text'] as String).toLowerCase().contains(needle)) {
          result.add(Chat.from({...r, 'preview': row['text']}));
          break;
        }
      }
    }
    return result;
  }

  Future<void> _member(DatabaseExecutor tx, int chat, int actor) async {
    if ((await tx.query(
      'chats',
      where: 'id=? AND (a=? OR b=?)',
      whereArgs: [chat, actor, actor],
    )).isEmpty)
      throw StateError('Диалог недоступен');
  }

  Future<List<Message>> messages(int chat, int actor) => db.transaction((
    tx,
  ) async {
    await _member(tx, chat, actor);
    await tx.update(
      'messages',
      {'is_read': 1},
      where: 'chat_id=? AND sender_id<>? AND is_read=0',
      whereArgs: [chat, actor],
    );
    return (await tx.rawQuery(
      '''SELECT m.*,EXISTS(SELECT 1 FROM hidden_messages h WHERE h.message_id=m.id AND h.user_id=$actor) hidden,
      CASE WHEN q.deleted=0 AND NOT EXISTS(SELECT 1 FROM hidden_messages h WHERE h.message_id=q.id AND h.user_id=$actor) THEN coalesce(nullif(q.text,''),CASE WHEN q.media_path IS NOT NULL THEN 'Вложение' END) END quote,
      (SELECT group_concat(emoji,'|') FROM reactions WHERE message_id=m.id) reactions FROM messages m
      LEFT JOIN messages q ON q.id=m.reply_id WHERE m.chat_id=? ORDER BY m.id DESC''',
      // reply_markup is stored verbatim; Message.from parses it defensively,
      // so unknown or foreign keyboard payloads are simply ignored.
      [chat],
    )).map(Message.from).toList();
  });

  Future<void> send(
    int chat,
    int actor,
    String text, {
    String? source,
    int? reply,
    InlineKeyboard? keyboard,
  }) async {
    if (text.trim().isEmpty && source == null) return;
    Directory? folder;
    String? relative;
    try {
      if (source != null) {
        final media = await Directory(
          p.join(root.path, 'media'),
        ).create(recursive: true);
        folder = await media.createTemp('file-');
        final dest = await File(
          source,
        ).copy(p.join(folder.path, p.basename(source)));
        relative = p.relative(dest.path, from: root.path);
      }
      await db.transaction((tx) async {
        await _member(tx, chat, actor);
        if (reply != null &&
            (await tx.query(
              'messages',
              where: 'chat_id=? AND id=? AND deleted=0',
              whereArgs: [chat, reply],
            )).isEmpty)
          throw StateError('Цитата недоступна');
        final c = (await tx.query(
          'chats',
          where: 'id=?',
          whereArgs: [chat],
        )).single;
        await tx.insert('messages', {
          'chat_id': chat,
          'sender_id': actor,
          'text': text,
          'media_path': relative,
          'timestamp': DateTime.now().millisecondsSinceEpoch,
          'is_read': c['is_self'],
          'reply_id': reply,
          'reply_markup': keyboard?.encode(),
        });
      });
    } catch (_) {
      if (folder != null) await folder.delete(recursive: true);
      rethrow;
    }
  }

  Future<void> react(
    int chat,
    int actor,
    int message,
    String emoji,
  ) => db.transaction((tx) async {
    await _member(tx, chat, actor);
    if ((await tx.query(
      'messages',
      where:
          'id=? AND chat_id=? AND deleted=0 AND NOT EXISTS(SELECT 1 FROM hidden_messages h WHERE h.message_id=messages.id AND h.user_id=$actor)',
      whereArgs: [message, chat],
    )).isEmpty)
      throw StateError('Сообщение недоступно');
    final removed = await tx.delete(
      'reactions',
      where: 'message_id=? AND user_id=? AND emoji=?',
      whereArgs: [message, actor, emoji],
    );
    if (removed == 0)
      await tx.insert('reactions', {
        'message_id': message,
        'user_id': actor,
        'emoji': emoji,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
  });
  Future<void> _messageAccess(
    DatabaseExecutor tx,
    int chat,
    int actor,
    int message, {
    bool owner = false,
  }) async {
    await _member(tx, chat, actor);
    final rows = await tx.query(
      'messages',
      where:
          'id=? AND chat_id=? AND deleted=0 AND NOT EXISTS(SELECT 1 FROM hidden_messages h WHERE h.message_id=messages.id AND h.user_id=$actor)',
      whereArgs: [message, chat],
    );
    if (rows.isEmpty || (owner && rows.single['sender_id'] != actor))
      throw const FormatException('Сообщение недоступно');
  }

  /// Local profiles have no bot backend, so inline keyboards never arrive and
  /// callback presses are rejected explicitly instead of silently doing nothing.
  @override
  Future<int?> callback(int chat, int actor, int message, String data) =>
      Future.error(
        const FormatException('Кнопки ботов доступны только в облачном режиме'),
      );

  @override
  Future<void> editMessage(int chat, int actor, int message, String text) =>
      db.transaction((tx) async {
        await _messageAccess(tx, chat, actor, message, owner: true);
        final row = (await tx.query(
          'messages',
          where: 'id=?',
          whereArgs: [message],
        )).single;
        if (text.length > 20000 ||
            (text.trim().isEmpty && row['media_path'] == null))
          throw const FormatException('Введите текст до 20 000 символов');
        await tx.update(
          'messages',
          {'text': text, 'edited_at': DateTime.now().millisecondsSinceEpoch},
          where: 'id=?',
          whereArgs: [message],
        );
      });
  @override
  Future<void> deleteMessage(
    int chat,
    int actor,
    int message, {
    bool everyone = false,
  }) => db.transaction((tx) async {
    await _messageAccess(tx, chat, actor, message, owner: everyone);
    if (everyone) {
      await tx.update(
        'messages',
        {'deleted': 1, 'pinned': 0, 'text': '', 'media_path': null},
        where: 'id=?',
        whereArgs: [message],
      );
      await tx.delete('reactions', where: 'message_id=?', whereArgs: [message]);
    } else {
      await tx.insert('hidden_messages', {
        'message_id': message,
        'user_id': actor,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
  });
  @override
  Future<void> pinMessage(int chat, int actor, int message, bool pinned) =>
      db.transaction((tx) async {
        await _messageAccess(tx, chat, actor, message);
        await tx.update(
          'messages',
          {'pinned': pinned ? 1 : 0},
          where: 'id=?',
          whereArgs: [message],
        );
      });
  Future<Map<String, dynamic>> preferences(int actor) async {
    final rows = await db.query(
      'preferences',
      where: 'user_id=?',
      whereArgs: [actor],
    );
    return rows.isEmpty
        ? {}
        : jsonDecode(rows.first['value'] as String) as Map<String, dynamic>;
  }

  Future<void> savePreferences(int actor, Map<String, dynamic> value) async {
    await db.insert('preferences', {
      'user_id': actor,
      'value': jsonEncode(value),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }
}
