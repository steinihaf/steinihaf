"""Settings. Defaults are deliberately small; override them in fxbot.toml next to the scanner."""
from __future__ import annotations

import tomllib
from dataclasses import dataclass, fields
from pathlib import Path


@dataclass
class Config:
    # --- Claude ---
    model: str = "claude-opus-5-5"
    effort: str = "medium"
    # --- hard risk limits, enforced in code whatever Claude answers ---
    max_risk_per_trade_pct: float = 0.5     # of balance, per trade
    max_total_risk_pct: float = 2.0         # sum of open risk across positions
    max_positions: int = 4
    max_per_currency: int = 2               # open positions that share a currency
    daily_loss_stop_pct: float = 2.0        # no new trades once today's loss reaches this
    max_drawdown_pct: float = 10.0          # from the starting equity: halts the bot for good
    min_stop_atr: float = 0.5               # stop distance bounds, in daily ATR
    max_stop_atr: float = 4.0
    max_spread_mult: float = 3.0            # skip an entry when spread > this x the usual one
    # --- behaviour ---
    magic: int = 20261121                   # tags the bot's own orders; it never touches others
    entry_delay_minutes: int = 75           # wait after the daily close (rollover spreads)
    manage_every_hours: float = 4.0
    symbol_suffix: str = ""                 # e.g. ".m" if your broker names pairs EURUSD.m
    terminal: str = ""                      # full path of the terminal64.exe to use; empty = the
                                            # MetaTrader 5 terminal Windows finds first
    symbols: str = ""                       # comma list to restrict the universe; empty = all 29
    state_dir: str = "bot_state"
    small_account: bool = False             # trade the smallest lot when the chosen risk is too
                                            # small for it, as long as that lot still fits
                                            # max_risk_per_trade_pct and the open-risk budget
    # --- real money: off unless the owner names the one account it may trade ---
    live_account: int = 0                   # 0 = demo accounts only. A real account's number
                                            # here lets the bot trade THAT account and no other.

    @classmethod
    def load(cls, path: str | Path | None = None) -> "Config":
        cfg = cls()
        path = Path(path) if path else Path(__file__).resolve().parent.parent / "fxbot.toml"
        if path.exists():
            data = tomllib.loads(path.read_text(encoding="utf-8"))
            known = {f.name: f.type for f in fields(cls)}
            for key, value in data.items():
                if key not in known:
                    raise ValueError(f"{path.name}: unknown setting {key!r}")
                setattr(cfg, key, type(getattr(cfg, key))(value))
        cfg.validate()
        return cfg

    def may_trade(self, login: int, is_demo: bool) -> bool:
        """Demo accounts always; a real account only when it is the one named in live_account."""
        return is_demo or (self.live_account != 0 and int(login) == self.live_account)

    def validate(self) -> None:
        if not 0 < self.max_risk_per_trade_pct <= 5:
            raise ValueError("max_risk_per_trade_pct must be between 0 and 5")
        if self.max_total_risk_pct < self.max_risk_per_trade_pct:
            raise ValueError("max_total_risk_pct must be at least max_risk_per_trade_pct")
        if not 0 < self.max_drawdown_pct <= 50:
            raise ValueError("max_drawdown_pct must be between 0 and 50")
        if not 0 < self.max_total_risk_pct <= 10:
            raise ValueError("max_total_risk_pct must be between 0 and 10")
        if self.max_positions < 1 or self.max_per_currency < 1:
            raise ValueError("max_positions and max_per_currency must be at least 1")
        if not 0 < self.min_stop_atr < self.max_stop_atr:
            raise ValueError("stop bounds must satisfy 0 < min_stop_atr < max_stop_atr")
