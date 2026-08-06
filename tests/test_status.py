from palstatus.rcon_status import count_players, ServerStatus
from palstatus.config import Config
from palstatus.bot import format_channel_name


def test_count_players_empty():
    assert count_players("") == 0
    assert count_players("   ") == 0


def test_count_players_header_only():
    assert count_players("name,playeruid,steamid") == 0


def test_count_players_rows():
    raw = (
        "name,playeruid,steamid\n"
        "Alice,111,76561198000000001\n"
        "Bob,222,76561198000000002\n"
    )
    assert count_players(raw) == 2


def test_count_players_no_header():
    raw = "Alice,111,76561198000000001\nBob,222,76561198000000002"
    assert count_players(raw) == 2


def test_format_online_with_max():
    cfg = Config(
        discord_token="x",
        discord_channel_id=1,
        rcon_host="127.0.0.1",
        rcon_port=25575,
        rcon_password="p",
        poll_interval_seconds=60,
        rcon_timeout_seconds=5.0,
        channel_name_online="🟢｜online｜{players}",
        channel_name_offline="🔴｜offline",
        max_players=32,
    )
    name = format_channel_name(cfg, ServerStatus(online=True, player_count=3))
    assert name == "🟢｜online｜3-32"


def test_format_offline():
    cfg = Config(
        discord_token="x",
        discord_channel_id=1,
        rcon_host="127.0.0.1",
        rcon_port=25575,
        rcon_password="p",
        poll_interval_seconds=60,
        rcon_timeout_seconds=5.0,
        channel_name_online="🟢｜online｜{players}",
        channel_name_offline="🔴｜offline",
        max_players=32,
    )
    name = format_channel_name(cfg, ServerStatus(online=False, player_count=0))
    assert name == "🔴｜offline"
