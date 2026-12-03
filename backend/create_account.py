"""Provision an individual pilot account in the configured SiteLedger database."""
import argparse
import getpass
import secrets

from backend.app import ROLES, initialize, password_digest, transaction


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("account")
    parser.add_argument("role", choices=ROLES)
    parser.add_argument("project")
    parser.add_argument("building")
    parser.add_argument("--also-assign", nargs=2, action="append", default=[],
                        metavar=("PROJECT", "BUILDING"), help="Additional assigned location (repeatable)")
    args = parser.parse_args()
    account = args.account.strip().lower()
    places = [(p.strip(), b.strip()) for p, b in [(args.project, args.building), *args.also_assign]]
    if not account or any(not p or not b for p, b in places) or account in ROLES:
        parser.error("Enter a unique personal account and a project and building.")
    password = getpass.getpass("New account password: ")
    if not password or password != getpass.getpass("Repeat password: "):
        parser.error("Enter matching, nonempty passwords.")
    salt = secrets.token_hex(16)
    credential = salt + ":" + password_digest(password, salt)
    initialize()
    with transaction() as db:
        if db.execute("SELECT 1 FROM accounts WHERE id=?", (account,)).fetchone():
            parser.error("This account already exists.")
        db.execute("INSERT INTO accounts VALUES(?,?,?)", (account, args.role, credential))
        for project, building in places:
            db.execute("INSERT OR IGNORE INTO buildings VALUES(?,?)", (project, building))
            db.execute("INSERT OR IGNORE INTO assignments VALUES(?,?)", (account, project))


if __name__ == "__main__":
    main()
