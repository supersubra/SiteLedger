"""Provision a contractor login linked to an existing contractor master."""
import argparse
import getpass
import secrets

from backend.app import ROLES, initialize, password_digest, transaction


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("account")
    parser.add_argument("contractor_id", type=int)
    args = parser.parse_args()
    account = args.account.strip().lower()
    if (not account or len(account) > 120 or account in (*ROLES, "contractor")
            or any(ord(char) < 32 or ord(char) == 127 for char in account)):
        parser.error("Enter a unique personal contractor account of 1–120 characters without control characters.")
    if not 0 < args.contractor_id <= 9223372036854775807:
        parser.error("Select an existing contractor master ID.")
    initialize()
    # Validate before prompting; recheck in the insertion transaction below.
    with transaction() as db:
        if not db.execute("SELECT 1 FROM contractors WHERE id=?", (args.contractor_id,)).fetchone():
            parser.error("Contractor does not exist; create the contractor master through Head Office first.")
        if db.execute("SELECT 1 FROM accounts WHERE id=?", (account,)).fetchone():
            parser.error("This account already exists.")
    password = getpass.getpass("New contractor account password: ")
    if not password or password != getpass.getpass("Repeat password: "):
        parser.error("Enter matching, nonempty passwords.")
    salt = secrets.token_hex(16)
    credential = salt + ":" + password_digest(password, salt)
    with transaction() as db:
        if not db.execute("SELECT 1 FROM contractors WHERE id=?", (args.contractor_id,)).fetchone():
            parser.error("Contractor no longer exists.")
        if db.execute("SELECT 1 FROM accounts WHERE id=?", (account,)).fetchone():
            parser.error("This account already exists.")
        db.execute("INSERT INTO accounts VALUES(?,'contractor',?)", (account, credential))
        db.execute("INSERT INTO contractor_accounts VALUES(?,?)", (account, args.contractor_id))
    print("Contractor account created. Head Office can now grant access to selected work packages.")


if __name__ == "__main__":
    main()
