/**
 * Runs a task on one server at a time, also when the app runs on several servers.
 * The lock lives in MySQL. If another server has it, the task is skipped this time.
 * MySQL frees the lock by itself when the connection ends, so a crash does not block it.
 */
async function runOnOneServer(pool, name, task) {
  const connection = await pool.getConnection();
  let locked = false;
  try {
    // The database name keeps testing and production apart on the same MySQL server.
    const [[row]] = await connection.query("SELECT GET_LOCK(CONCAT(DATABASE(), '.', ?), 0) AS locked", [name]);
    locked = row.locked === 1;
    if (locked) await task();
  } finally {
    if (locked) {
      try {
        await connection.query("SELECT RELEASE_LOCK(CONCAT(DATABASE(), '.', ?))", [name]);
        connection.release();
      } catch {
        connection.destroy();
      }
    } else {
      connection.release();
    }
  }
}

module.exports = { runOnOneServer };
