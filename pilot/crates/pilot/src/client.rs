//! Talking to the daemon, starting it when it is not there.
use serde_json::Value;
use std::io::{BufRead, BufReader, Write};
use std::os::unix::net::UnixStream;
use std::time::Duration;

pub struct Client {
    reader: BufReader<UnixStream>,
    writer: UnixStream,
}

impl Client {
    pub fn connect() -> Result<Client, String> {
        let open = || UnixStream::connect(pilot_config::socket());
        let stream = match open() {
            Ok(stream) => stream,
            Err(_) => {
                // Outside a session (labs, tests) there is no service to start.
                if std::env::var_os("PILOT_NO_START").is_none() {
                    let _ = std::process::Command::new("systemctl").args(["--user", "start", "eshos-pilot"]).output();
                }
                (0..40)
                    .find_map(|_| {
                        std::thread::sleep(Duration::from_millis(50));
                        open().ok()
                    })
                    .ok_or("Pilot isn't running. Start it with: systemctl --user start eshos-pilot")?
            }
        };
        let writer = stream.try_clone().map_err(|e| e.to_string())?;
        Ok(Client { reader: BufReader::new(stream), writer })
    }

    pub fn call(&mut self, ask: &Value) -> Result<Value, String> {
        writeln!(self.writer, "{ask}").map_err(|e| e.to_string())?;
        let mut line = String::new();
        self.reader.read_line(&mut line).map_err(|e| e.to_string())?;
        let mut reply: Value = serde_json::from_str(&line).map_err(|_| "Pilot stopped.".to_string())?;
        match reply["error"].take() {
            Value::String(error) => Err(error),
            _ => Ok(reply["ok"].take()),
        }
    }
}

pub fn call(ask: Value) -> Result<Value, String> {
    Client::connect()?.call(&ask)
}
