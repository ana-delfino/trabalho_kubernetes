from .entities import Repository
import psycopg2


class PostgresRepository(Repository):
    def __init__(self, db_string):
        self.db_string = db_string
        self.conn = psycopg2.connect(self.db_string)
        self._create_game_table()

    def _execute(self, sql, params=None, fetchone=False):
        """Executa um comando. Se a conexão caiu (ex.: o Pod do Postgres foi recriado),
        reconecta e tenta mais uma vez, em vez de falhar até o backend ser reiniciado."""
        for attempt in (1, 2):
            try:
                if self.conn.closed:
                    self.conn = psycopg2.connect(self.db_string)
                with self.conn.cursor() as cursor:
                    cursor.execute(sql, params)
                    result = cursor.fetchone() if fetchone else None
                self.conn.commit()
                return result
            except (psycopg2.OperationalError, psycopg2.InterfaceError):
                if not self.conn.closed:
                    self.conn.close()
                if attempt == 2:
                    raise
            except Exception:
                if not self.conn.closed:
                    self.conn.rollback()
                raise

    def _create_game_table(self):
        try:
            self._execute('''
                CREATE TABLE IF NOT EXISTS game (
                    game_id TEXT PRIMARY KEY,
                    password TEXT,
                    attempts INTEGER
                )
            ''')
        except (psycopg2.errors.UniqueViolation, psycopg2.errors.DuplicateTable):
            # Várias réplicas/workers sobem juntos e tentam criar a tabela ao mesmo tempo:
            # se outro processo já criou, a transação foi desfeita e basta seguir.
            pass

    def store(self, game_id, data: dict):
        self._execute('''
            INSERT INTO game (game_id, password, attempts)
            VALUES (%s, %s, %s)
        ''', (game_id, data["password"], 0))

    def retrieve(self, game_id):
        result = self._execute('''
            SELECT game_id, password, attempts
            FROM game
            WHERE game_id = %s
        ''', (game_id,), fetchone=True)

        if result:
            game_id, password, attempts = result
            return {"password": password, "attempts": attempts}
        return None
