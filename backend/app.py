"""SiteLedger local demonstration service. Monetary values are integer paise."""
import base64
import hashlib
import json
import os
import secrets
import sqlite3
from contextlib import contextmanager
from datetime import date
from pathlib import Path
from time import time
from uuid import UUID

from fastapi import Depends, FastAPI, Header, HTTPException, Path as ApiPath, Query as ApiQuery
from pydantic import BaseModel, Field, field_validator, model_validator
from typing import Literal, Optional

from backend.commercial import SCHEMA as COMMERCIAL_SCHEMA, install as install_commercial
from backend.operations import SCHEMA as OPERATIONS_SCHEMA, install as install_operations
from backend.materials import SCHEMA as MATERIALS_SCHEMA, install as install_materials
from backend.tools import SCHEMA as TOOLS_SCHEMA, install as install_tools, validate_hire_claim
from backend.customer_measurements import SCHEMA as CUSTOMER_MEASUREMENTS_SCHEMA, install as install_customer_measurements
from backend.cost_report import install as install_cost_report
from backend.subcontracts import SCHEMA as SUBCONTRACTS_SCHEMA, install as install_subcontracts

app = FastAPI(title="SiteLedger expense demo", version="0.1")
ROLES = ("technician", "supervisor", "siteengineer", "pm", "headoffice")
PROJECT = "CityCare Block A electrification"
BUILDING = "Block A"
SCHEMA = """
CREATE TABLE IF NOT EXISTS accounts(id TEXT PRIMARY KEY, role TEXT NOT NULL, credential TEXT);
CREATE TABLE IF NOT EXISTS buildings(project TEXT, building TEXT, PRIMARY KEY(project,building));
CREATE TABLE IF NOT EXISTS assignments(account TEXT REFERENCES accounts, project TEXT, PRIMARY KEY(account,project));
CREATE TABLE IF NOT EXISTS sessions(token TEXT PRIMARY KEY, actor TEXT NOT NULL, expires INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS claims(
 id INTEGER PRIMARY KEY, client_id TEXT UNIQUE NOT NULL, owner TEXT NOT NULL, digest TEXT NOT NULL,
 details TEXT NOT NULL, amount INTEGER NOT NULL, status TEXT NOT NULL, reviewer TEXT, version INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS events(claim INTEGER REFERENCES claims, version INTEGER, actor TEXT,
 action TEXT, at TEXT DEFAULT CURRENT_TIMESTAMP, PRIMARY KEY(claim,version));
CREATE TABLE IF NOT EXISTS payments(claim INTEGER PRIMARY KEY REFERENCES claims, paid_on TEXT, reference TEXT);
CREATE TABLE IF NOT EXISTS postings(claim INTEGER PRIMARY KEY REFERENCES payments, project TEXT, building TEXT,
 head TEXT, amount INTEGER CHECK(amount>0));
CREATE TABLE IF NOT EXISTS claim_submissions(
 claim INTEGER NOT NULL REFERENCES claims, cycle INTEGER NOT NULL, client_id TEXT NOT NULL UNIQUE,
 digest TEXT NOT NULL, details TEXT NOT NULL, amount INTEGER NOT NULL, submit_version INTEGER NOT NULL,
 route TEXT NOT NULL, PRIMARY KEY(claim,cycle));
CREATE TABLE IF NOT EXISTS claim_event_details(
 claim INTEGER NOT NULL REFERENCES claims, version INTEGER NOT NULL, cycle INTEGER NOT NULL,
 reason TEXT NOT NULL DEFAULT '', PRIMARY KEY(claim,version));
CREATE TABLE IF NOT EXISTS claim_allocations(
 claim INTEGER PRIMARY KEY REFERENCES claims, head TEXT NOT NULL, actor TEXT NOT NULL, version INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS claim_allocation_history(
 claim INTEGER NOT NULL REFERENCES claims, version INTEGER NOT NULL, cycle INTEGER NOT NULL,
 head TEXT NOT NULL, actor TEXT NOT NULL, PRIMARY KEY(claim,version));
CREATE TABLE IF NOT EXISTS customers(
 id INTEGER PRIMARY KEY, name TEXT NOT NULL, name_key TEXT NOT NULL UNIQUE, contact TEXT NOT NULL DEFAULT '');
CREATE TABLE IF NOT EXISTS contractors(
 id INTEGER PRIMARY KEY, name TEXT NOT NULL, name_key TEXT NOT NULL UNIQUE, trade TEXT NOT NULL DEFAULT '');
CREATE TABLE IF NOT EXISTS project_settings(
 project TEXT PRIMARY KEY, customer_id INTEGER REFERENCES customers,
 breakdown_depth INTEGER NOT NULL CHECK(breakdown_depth IN (2,3)));
CREATE TABLE IF NOT EXISTS work_packages(
 id INTEGER PRIMARY KEY, project TEXT NOT NULL, parent_id INTEGER REFERENCES work_packages,
 level INTEGER NOT NULL CHECK(level BETWEEN 1 AND 3), name TEXT NOT NULL, name_key TEXT NOT NULL);
CREATE UNIQUE INDEX IF NOT EXISTS package_sibling_names
 ON work_packages(project, COALESCE(parent_id,0), name_key);
CREATE TABLE IF NOT EXISTS contractor_accounts(
 account TEXT PRIMARY KEY REFERENCES accounts, contractor_id INTEGER NOT NULL REFERENCES contractors);
CREATE TABLE IF NOT EXISTS package_assignments(
 account TEXT REFERENCES contractor_accounts, package_id INTEGER REFERENCES work_packages,
 PRIMARY KEY(account,package_id));
"""


@contextmanager
def transaction():
    path = Path(os.environ.get("SITELEDGER_DB", ".siteledger/demo.sqlite"))
    path.parent.mkdir(parents=True, exist_ok=True)
    db = sqlite3.connect(path, timeout=10)
    db.row_factory = sqlite3.Row
    try:
        db.execute("PRAGMA foreign_keys=ON")
        db.execute("BEGIN IMMEDIATE")
        yield db
        db.commit()
    finally:
        db.close()


@app.on_event("startup")
def initialize():
    with transaction() as db:
        db.executescript(SCHEMA + COMMERCIAL_SCHEMA + OPERATIONS_SCHEMA + MATERIALS_SCHEMA + TOOLS_SCHEMA + SUBCONTRACTS_SCHEMA + CUSTOMER_MEASUREMENTS_SCHEMA)
        # Add immutable cycles without rewriting shipped claims, digests, events or payment rows.
        db.execute("INSERT OR IGNORE INTO claim_submissions "
                   "SELECT id,1,client_id,digest,details,amount,1, "
                   "CASE WHEN amount>1000000 THEN '[\"supervisor\",\"siteengineer\",\"pm\"]' "
                   "ELSE '[\"supervisor\",\"siteengineer\"]' END FROM claims "
                   "WHERE id NOT IN (SELECT claim FROM claim_submissions)")
        db.execute("INSERT OR IGNORE INTO buildings VALUES(?,?)", (PROJECT, BUILDING))
        for role in ROLES:
            created = db.execute("INSERT OR IGNORE INTO accounts VALUES(?,?,NULL)", (role, role))
            # Seed access only for new demo accounts; restarting must never undo a revocation.
            if created.rowcount:
                db.execute("INSERT OR IGNORE INTO assignments VALUES(?,?)", (role, PROJECT))


def locations(db, actor):
    # Package access must never become employee/project access, even with stale assignment rows.
    if actor["role"] not in ROLES:
        return []
    return [dict(row) for row in db.execute(
        "SELECT project, building FROM buildings WHERE ?='headoffice' OR project IN "
        "(SELECT project FROM assignments WHERE account=?) ORDER BY project, building",
        (actor["role"], actor["id"]))]


def require_location(db, actor, project, building):
    if {"project": project, "building": building} not in locations(db, actor):
        raise HTTPException(422, "This project/building is unavailable or no longer assigned. "
                            "Refresh your locations; saved claims remain on this device.")


def password_digest(password, salt):
    return hashlib.pbkdf2_hmac("sha256", password.encode(), bytes.fromhex(salt), 600_000).hex()


class Login(BaseModel):
    account: str
    password: str


@app.post("/v1/login")
def login(data: Login):
    account = data.account.strip().lower()
    token = secrets.token_urlsafe(32)
    with transaction() as db:
        actor = db.execute("SELECT * FROM accounts WHERE id=?", (account,)).fetchone()
        valid = False
        if actor and actor["credential"]:
            salt, digest = actor["credential"].split(":")
            valid = secrets.compare_digest(password_digest(data.password, salt), digest)
        elif actor and account in ROLES:
            demo = os.environ.get("SITELEDGER_DEMO_PASSWORD", "")
            valid = bool(demo) and secrets.compare_digest(demo.encode(), data.password.encode())
        if not valid:
            raise HTTPException(401, "Invalid account or password")
        db.execute("INSERT INTO sessions VALUES(?,?,?)",
                   (hashlib.sha256(token.encode()).hexdigest(), account, int(time()) + 3600))
        return {"token": token, "account": account, "role": actor["role"], "locations": locations(db, actor)}


def current_actor(authorization: str = Header(default="")):
    token = authorization.removeprefix("Bearer ")
    with transaction() as db:
        row = db.execute("SELECT a.id,a.role FROM sessions JOIN accounts a ON a.id=sessions.actor WHERE token=? AND expires>?",
                         (hashlib.sha256(token.encode()).hexdigest(), int(time()))).fetchone()
    if not row:
        raise HTTPException(401, "Sign in to sync or review claims")
    return dict(row)


@app.get("/v1/me")
def me(actor=Depends(current_actor)):
    with transaction() as db:
        return {"account": actor["id"], "role": actor["role"], "locations": locations(db, actor)}


def office_actor(actor=Depends(current_actor)):
    if actor["role"] != "headoffice":
        raise HTTPException(403, "Only Head Office can manage projects and assignments")
    return actor


def location_name(value):
    value = value.strip()
    if not value or len(value) > 120 or any(ord(char) < 32 or ord(char) == 127 for char in value):
        raise ValueError("Use a name of 1–120 characters without control characters")
    return value


class NewProject(BaseModel):
    project: str
    buildings: list[str] = Field(min_length=1, max_length=100)

    @field_validator("project")
    @classmethod
    def valid_project(cls, value):
        return location_name(value)

    @field_validator("buildings")
    @classmethod
    def valid_buildings(cls, values):
        values = [location_name(value) for value in values]
        if len(values) != len(set(values)):
            raise ValueError("Building names must be distinct within a project")
        return values


class NewBuilding(BaseModel):
    project: str
    building: str

    @field_validator("project", "building")
    @classmethod
    def valid_name(cls, value):
        return location_name(value)


class Assignment(BaseModel):
    account: str = Field(min_length=1, max_length=120)
    project: str
    assigned: bool = Field(strict=True)

    @field_validator("account")
    @classmethod
    def valid_account(cls, value):
        value = value.strip().lower()
        if not value:
            raise ValueError("Select an existing employee")
        return value

    @field_validator("project")
    @classmethod
    def valid_project(cls, value):
        return location_name(value)


def project_exists(db, project):
    if not db.execute("SELECT 1 FROM buildings WHERE project=?", (project,)).fetchone():
        raise HTTPException(404, "Project does not exist")


@app.get("/v1/office/projects")
def office_projects(actor=Depends(office_actor)):
    # Project names remain the existing identity, including those in historical claim JSON.
    with transaction() as db:
        projects = {}
        for row in db.execute("SELECT project,building FROM buildings ORDER BY project,building"):
            projects.setdefault(row["project"], []).append(row["building"])
        return [{"project": project, "buildings": buildings} for project, buildings in projects.items()]


@app.post("/v1/office/projects")
def create_project(data: NewProject, actor=Depends(office_actor)):
    with transaction() as db:
        if db.execute("SELECT 1 FROM buildings WHERE project=?", (data.project,)).fetchone():
            raise HTTPException(409, "Project already exists; add a building instead")
        db.executemany("INSERT INTO buildings VALUES(?,?)", [(data.project, b) for b in data.buildings])
        return {"project": data.project, "buildings": sorted(data.buildings)}


@app.post("/v1/office/buildings")
def create_building(data: NewBuilding, actor=Depends(office_actor)):
    with transaction() as db:
        project_exists(db, data.project)
        if db.execute("SELECT 1 FROM buildings WHERE project=? AND building=?",
                      (data.project, data.building)).fetchone():
            raise HTTPException(409, "Building already exists in this project")
        db.execute("INSERT INTO buildings VALUES(?,?)", (data.project, data.building))
        return {"project": data.project, "building": data.building}


@app.get("/v1/office/employees")
def office_employees(actor=Depends(office_actor)):
    with transaction() as db:
        return [{"account": row["id"], "role": row["role"], "projects": [assignment["project"]
                 for assignment in db.execute("SELECT project FROM assignments WHERE account=? ORDER BY project",
                                              (row["id"],))]}
                for row in db.execute("SELECT id,role FROM accounts WHERE role != 'contractor' ORDER BY id")]


@app.post("/v1/office/assignments")
def assign_employee(data: Assignment, actor=Depends(office_actor)):
    with transaction() as db:
        project_exists(db, data.project)
        employee = db.execute("SELECT role FROM accounts WHERE id=?", (data.account,)).fetchone()
        if not employee:
            raise HTTPException(404, "Employee does not exist; provision an account first")
        if employee["role"] not in ROLES:
            raise HTTPException(422, "Contractor access must be assigned by package")
        if data.assigned:
            db.execute("INSERT OR IGNORE INTO assignments VALUES(?,?)", (data.account, data.project))
        else:
            db.execute("DELETE FROM assignments WHERE account=? AND project=?", (data.account, data.project))
        return {"account": data.account, "project": data.project, "assigned": data.assigned}


class MasterName(BaseModel):
    name: str

    @field_validator("name")
    @classmethod
    def valid_name(cls, value):
        return location_name(value)


def optional_master_text(value):
    value = value.strip()
    if len(value) > 240 or any(ord(char) < 32 or ord(char) == 127 for char in value):
        raise ValueError("Use at most 240 characters without control characters")
    return value


class NewCustomer(MasterName):
    contact: str = ""

    @field_validator("contact")
    @classmethod
    def valid_contact(cls, value):
        return optional_master_text(value)


class NewContractor(MasterName):
    trade: str = ""

    @field_validator("trade")
    @classmethod
    def valid_trade(cls, value):
        return optional_master_text(value)


def create_master(db, table, field, data):
    # table/field are constants supplied only by the two routes below.
    if db.execute(f"SELECT 1 FROM {table} WHERE name_key=?", (data.name.casefold(),)).fetchone():
        raise HTTPException(409, "This name already exists")
    cursor = db.execute(f"INSERT INTO {table}(name,name_key,{field}) VALUES(?,?,?)",
                        (data.name, data.name.casefold(), getattr(data, field)))
    return {"id": cursor.lastrowid, "name": data.name, field: getattr(data, field)}


@app.get("/v1/office/customers")
def office_customers(actor=Depends(office_actor)):
    with transaction() as db:
        return [dict(row) for row in db.execute("SELECT id,name,contact FROM customers ORDER BY name_key,id")]


@app.post("/v1/office/customers")
def create_customer(data: NewCustomer, actor=Depends(office_actor)):
    with transaction() as db:
        return create_master(db, "customers", "contact", data)


@app.get("/v1/office/contractors")
def office_contractors(actor=Depends(office_actor)):
    with transaction() as db:
        return [dict(row) for row in db.execute("SELECT id,name,trade FROM contractors ORDER BY name_key,id")]


@app.post("/v1/office/contractors")
def create_contractor(data: NewContractor, actor=Depends(office_actor)):
    with transaction() as db:
        return create_master(db, "contractors", "trade", data)


class ProjectSettings(BaseModel):
    project: str
    customer_id: Optional[int] = Field(default=None, strict=True, gt=0, le=9223372036854775807)
    breakdown_depth: Literal[2, 3] = 3

    @field_validator("project")
    @classmethod
    def valid_project(cls, value):
        return location_name(value)

    @field_validator("breakdown_depth", mode="before")
    @classmethod
    def strict_depth(cls, value):
        if type(value) is not int:
            raise ValueError("Breakdown depth must be 2 or 3")
        return value


def get_project_settings(db, project):
    project_exists(db, project)
    row = db.execute("SELECT project,customer_id,breakdown_depth FROM project_settings WHERE project=?",
                     (project,)).fetchone()
    return dict(row) if row else {"project": project, "customer_id": None, "breakdown_depth": 3}


@app.get("/v1/office/project-settings")
def office_project_settings(project: str, actor=Depends(office_actor)):
    with transaction() as db:
        return get_project_settings(db, project)


@app.post("/v1/office/project-settings")
def save_project_settings(data: ProjectSettings, actor=Depends(office_actor)):
    with transaction() as db:
        previous = get_project_settings(db, data.project)
        if data.customer_id is not None and not db.execute(
                "SELECT 1 FROM customers WHERE id=?", (data.customer_id,)).fetchone():
            raise HTTPException(404, "Customer does not exist")
        if previous["breakdown_depth"] != data.breakdown_depth and db.execute(
                "SELECT 1 FROM work_packages WHERE project=?", (data.project,)).fetchone():
            raise HTTPException(409, "Breakdown depth is locked after creating work packages")
        db.execute("INSERT INTO project_settings(project,customer_id,breakdown_depth) VALUES(?,?,?) "
                   "ON CONFLICT(project) DO UPDATE SET customer_id=excluded.customer_id, "
                   "breakdown_depth=excluded.breakdown_depth",
                   (data.project, data.customer_id, data.breakdown_depth))
        return data.model_dump()


class NewWorkPackage(MasterName):
    project: str
    parent_id: Optional[int] = Field(default=None, strict=True, gt=0, le=9223372036854775807)

    @field_validator("project")
    @classmethod
    def valid_project(cls, value):
        return location_name(value)


@app.get("/v1/office/work-packages")
def office_work_packages(project: str, actor=Depends(office_actor)):
    with transaction() as db:
        project_exists(db, project)
        return [dict(row) for row in db.execute(
            "SELECT id,project,parent_id,level,name FROM work_packages WHERE project=? ORDER BY id", (project,))]


@app.post("/v1/office/work-packages")
def create_work_package(data: NewWorkPackage, actor=Depends(office_actor)):
    with transaction() as db:
        settings = get_project_settings(db, data.project)
        level = 1
        if data.parent_id is not None:
            parent = db.execute("SELECT project,level FROM work_packages WHERE id=?", (data.parent_id,)).fetchone()
            if not parent or parent["project"] != data.project:
                raise HTTPException(422, "Parent must be an existing work package in the same project")
            level = parent["level"] + 1
        if level > settings["breakdown_depth"]:
            raise HTTPException(422, "This project has reached its configured breakdown depth")
        if db.execute("SELECT 1 FROM work_packages WHERE project=? AND parent_id IS ? AND name_key=?",
                      (data.project, data.parent_id, data.name.casefold())).fetchone():
            raise HTTPException(409, "This work package name already exists under the selected parent")
        cursor = db.execute("INSERT INTO work_packages(project,parent_id,level,name,name_key) VALUES(?,?,?,?,?)",
                            (data.project, data.parent_id, level, data.name, data.name.casefold()))
        return {"id": cursor.lastrowid, "project": data.project, "parent_id": data.parent_id,
                "level": level, "name": data.name}


@app.get("/v1/office/contractor-accounts")
def office_contractor_accounts(actor=Depends(office_actor)):
    with transaction() as db:
        return [dict(row) for row in db.execute(
            "SELECT ca.account,ca.contractor_id,c.name AS contractor_name FROM contractor_accounts ca "
            "JOIN contractors c ON c.id=ca.contractor_id JOIN accounts a ON a.id=ca.account "
            "WHERE a.role='contractor' ORDER BY ca.account")]


class PackageAssignment(BaseModel):
    account: str = Field(min_length=1, max_length=120)
    package_id: int = Field(strict=True, gt=0, le=9223372036854775807)
    assigned: bool = Field(strict=True)

    @field_validator("account")
    @classmethod
    def valid_account(cls, value):
        value = value.strip().lower()
        if not value:
            raise ValueError("Select an existing contractor account")
        return value


@app.get("/v1/office/package-assignments")
def office_package_assignments(project: str, actor=Depends(office_actor)):
    with transaction() as db:
        project_exists(db, project)
        return [dict(row) for row in db.execute(
            "SELECT pa.account,pa.package_id FROM package_assignments pa "
            "JOIN work_packages p ON p.id=pa.package_id WHERE p.project=? ORDER BY pa.account,pa.package_id",
            (project,))]


@app.post("/v1/office/package-assignments")
def assign_package(data: PackageAssignment, actor=Depends(office_actor)):
    with transaction() as db:
        if not db.execute("SELECT 1 FROM work_packages WHERE id=?", (data.package_id,)).fetchone():
            raise HTTPException(404, "Work package does not exist")
        if not db.execute("SELECT 1 FROM contractor_accounts ca JOIN accounts a ON a.id=ca.account "
                          "WHERE ca.account=? AND a.role='contractor'", (data.account,)).fetchone():
            raise HTTPException(404, "Contractor account does not exist; provision a linked account first")
        if data.assigned:
            db.execute("INSERT OR IGNORE INTO package_assignments VALUES(?,?)", (data.account, data.package_id))
        else:
            db.execute("DELETE FROM package_assignments WHERE account=? AND package_id=?",
                       (data.account, data.package_id))
        return data.model_dump()


@app.get("/v1/contractor/packages")
def contractor_packages(actor=Depends(current_actor)):
    if actor["role"] != "contractor":
        raise HTTPException(403, "Only contractor accounts can use this view")
    with transaction() as db:
        # Exact-node grants: neither parent/sibling names nor unrelated project data are returned.
        return [dict(row) for row in db.execute(
            "SELECT p.id,p.project,p.level,p.name FROM work_packages p "
            "JOIN package_assignments pa ON pa.package_id=p.id "
            "JOIN contractor_accounts ca ON ca.account=pa.account WHERE ca.account=? ORDER BY p.project,p.id",
            (actor["id"],))]


class Allowance(BaseModel):
    client_id: UUID
    project: str
    building: str
    expense_date: date
    kind: Literal["Daily", "Food", "Conveyance"]
    days: int = Field(strict=True, ge=1, le=366)
    rate_paise: int = Field(strict=True, ge=1, le=100000000)
    description: str = Field(min_length=1, max_length=500, pattern=r"\S")
    filename: str = Field(min_length=1, max_length=255, pattern=r"\S")
    receipt: str = Field(min_length=4, max_length=2796204)
    category: Literal["Allowance", "Stay rent", "Travel", "Tool rental", "Petty purchase", "Other"] = "Allowance"
    vendor: str = Field(default="", max_length=240)
    period_start: Optional[date] = None
    period_end: Optional[date] = None
    tool_reference: str = Field(default="", max_length=240)
    hire_charge_id: Optional[int] = Field(default=None, strict=True, ge=1, le=9223372036854775807)

    @model_validator(mode="after")
    def expense_details(self):
        if (self.period_start is None) != (self.period_end is None):
            raise ValueError("Enter both period dates")
        if self.period_start and self.period_end < self.period_start:
            raise ValueError("Period end must be on or after its start")
        if self.category in ("Stay rent", "Tool rental") and not self.period_start:
            raise ValueError("Enter the expense period")
        if self.category == "Stay rent" and not self.vendor.strip():
            raise ValueError("Enter the landlord or vendor")
        if self.category == "Tool rental" and not self.tool_reference.strip():
            raise ValueError("Enter the tool reference")
        return self


def current_cycle(db, claim):
    return db.execute("SELECT * FROM claim_submissions WHERE claim=? ORDER BY cycle DESC LIMIT 1", (claim,)).fetchone()


def default_head(category):
    if category == "Other":
        return None
    return "Material" if category == "Petty purchase" else "Site overhead"


def detail(db, row):
    data = json.loads(row["details"])
    data.pop("receipt")
    data.setdefault("category", "Allowance")
    payment = db.execute("SELECT paid_on,reference FROM payments WHERE claim=?", (row["id"],)).fetchone()
    data["payment"] = dict(payment) if payment else None
    snapshot = current_cycle(db, row["id"])
    route = json.loads(snapshot["route"])
    allocation = db.execute("SELECT head,actor,version FROM claim_allocations WHERE claim=?", (row["id"],)).fetchone()
    data["cost_head"] = allocation["head"] if allocation else default_head(data["category"])
    data["allocation"] = dict(allocation) if allocation else None
    submissions = []
    for cycle in db.execute("SELECT * FROM claim_submissions WHERE claim=? ORDER BY cycle", (row["id"],)):
        payload = json.loads(cycle["details"])
        payload.pop("receipt")
        payload.setdefault("category", "Allowance")
        submissions.append(dict(payload, cycle=cycle["cycle"], version=cycle["submit_version"], amount=cycle["amount"]))
    # A missing assigned reviewer is visible instead of silently skipping an operational step.
    missing = [role for role in route if not db.execute(
        "SELECT 1 FROM accounts a JOIN assignments x ON x.account=a.id "
        "WHERE a.role=? AND x.project=? AND a.id<>?", (role, data["project"], row["owner"])).fetchone()]
    return dict(data, claimant=row["owner"], number=f"EXP-{row['id']:04d}", id=row["id"], amount=row["amount"],
                status=row["status"], reviewer=row["reviewer"], version=row["version"], cycle=snapshot["cycle"],
                route=route, missing_reviewers=missing, submissions=submissions,
                history=[dict(e) for e in db.execute(
                    "SELECT e.actor,e.action,e.at,COALESCE(d.cycle,1) AS cycle,COALESCE(d.reason,'') AS reason,a.head AS cost_head "
                    "FROM events e LEFT JOIN claim_event_details d ON d.claim=e.claim AND d.version=e.version "
                    "LEFT JOIN claim_allocation_history a ON a.claim=e.claim AND a.version=e.version "
                    "WHERE e.claim=? ORDER BY e.version", (row["id"],))])


def checked_payload(data):
    try:
        receipt = base64.b64decode(data.receipt, validate=True)
    except ValueError:
        raise HTTPException(422, "Invalid receipt encoding")
    if len(receipt) > 2097152 or not receipt.startswith((b"%PDF-", b"\xff\xd8\xff", b"\x89PNG\r\n\x1a\n")):
        raise HTTPException(422, "Attach a PDF, JPEG or PNG up to 2 MiB")
    # Missing new fields must not alter the canonical representation of old outbox payloads.
    payload = data.model_dump_json(exclude_unset=True)
    return payload, hashlib.sha256(payload.encode()).hexdigest()


def same_submission(snapshot, data, digest):
    return snapshot["digest"] == digest or Allowance.model_validate_json(snapshot["details"]).model_dump() == data.model_dump()


def submission_route(data, actor):
    route = ["supervisor", "siteengineer"] if actor["role"] == "technician" else ["siteengineer"]
    if data.days * data.rate_paise > 1000000 or data.category == "Tool rental":
        route.append("pm")
    return route


def save_submission(db, claim, cycle, data, payload, digest, version, actor):
    route = submission_route(data, actor)
    db.execute("INSERT INTO claim_submissions VALUES(?,?,?,?,?,?,?,?)",
               (claim, cycle, str(data.client_id), digest, payload, data.days * data.rate_paise, version, json.dumps(route)))


@app.post("/v1/claims")
def submit(data: Allowance, actor=Depends(current_actor)):
    if actor["role"] not in ("technician", "supervisor"):
        raise HTTPException(403, "Only assigned technicians and supervisors can submit expenses")
    payload, digest = checked_payload(data)
    key = str(data.client_id)
    with transaction() as db:
        require_location(db, actor, data.project, data.building)
        snapshot = db.execute("SELECT * FROM claim_submissions WHERE client_id=?", (key,)).fetchone()
        if snapshot:
            row = db.execute("SELECT * FROM claims WHERE id=?", (snapshot["claim"],)).fetchone()
            if row["owner"] != actor["id"] or snapshot["cycle"] != 1 or not same_submission(snapshot, data, digest):
                raise HTTPException(409, "Submission key already used for a different claim")
            return dict(detail(db, row), client_id=key)
        hire_charge = validate_hire_claim(db, data, actor)
        route = submission_route(data, actor)
        cursor = db.execute("INSERT INTO claims(client_id,owner,digest,details,amount,status,reviewer,version) "
                            "VALUES(?,?,?,?,?,'Submitted',?,1)",
                            (key, actor["id"], digest, payload, data.days * data.rate_paise, route[0]))
        if hire_charge is not None:
            db.execute("UPDATE tool_charges SET claim_id=? WHERE id=?", (cursor.lastrowid, hire_charge["id"]))
        save_submission(db, cursor.lastrowid, 1, data, payload, digest, 1, actor)
        db.execute("INSERT INTO events(claim,version,actor,action) VALUES(?,1,?,'Submit')",
                   (cursor.lastrowid, actor["id"]))
        return detail(db, db.execute("SELECT * FROM claims WHERE id=?", (cursor.lastrowid,)).fetchone())


# Existing claims keep their original serialized project and building.
CLAIM_SCOPE = """(? IN ('technician','supervisor','siteengineer','pm','headoffice')) AND
    (? = 'headoffice' OR json_extract(details,'$.project') IN
    (SELECT project FROM assignments WHERE account=?)) AND (? != 'technician' OR owner=?)"""


def scope_params(actor):
    return actor["role"], actor["role"], actor["id"], actor["role"], actor["id"]


def scoped_claim(db, claim, actor):
    return db.execute(f"SELECT * FROM claims WHERE id=? AND {CLAIM_SCOPE}",
                      (claim, *scope_params(actor))).fetchone()


@app.get("/v1/claims")
def claims(actor=Depends(current_actor)):
    with transaction() as db:
        return [detail(db, row) for row in db.execute(
            f"SELECT * FROM claims WHERE {CLAIM_SCOPE} ORDER BY id DESC", scope_params(actor))]


@app.get("/v1/claims/{claim}/receipt")
def evidence(claim: int = ApiPath(ge=1, le=9223372036854775807), cycle: Optional[int] = ApiQuery(default=None, ge=1, le=9223372036854775807),
             actor=Depends(current_actor)):
    with transaction() as db:
        row = scoped_claim(db, claim, actor)
        if not row:
            raise HTTPException(404)
        if cycle is not None:
            snapshot = db.execute("SELECT details FROM claim_submissions WHERE claim=? AND cycle=?", (claim, cycle)).fetchone()
            if not snapshot:
                raise HTTPException(404, "Submission cycle not found")
            stored = json.loads(snapshot["details"])
        else:
            stored = json.loads(row["details"])
        return {"receipt": stored["receipt"]}


class Resubmission(BaseModel):
    version: int = Field(strict=True, ge=1, le=9223372036854775807)
    claim: Allowance


@app.post("/v1/claims/{claim}/resubmit")
def resubmit(data: Resubmission, claim: int = ApiPath(ge=1, le=9223372036854775807), actor=Depends(current_actor)):
    payload, digest = checked_payload(data.claim)
    with transaction() as db:
        row = scoped_claim(db, claim, actor)
        if not row:
            raise HTTPException(404)
        if row["owner"] != actor["id"] or actor["role"] not in ("technician", "supervisor"):
            raise HTTPException(403, "Only the claimant can resubmit a returned expense")
        previous = json.loads(row["details"])
        if (previous["project"], previous["building"]) != (data.claim.project, data.claim.building):
            raise HTTPException(422, "Keep the original claim location when correcting it")
        snapshot = db.execute("SELECT * FROM claim_submissions WHERE client_id=?", (str(data.claim.client_id),)).fetchone()
        if snapshot:
            if (snapshot["claim"] == claim and snapshot["cycle"] > 1 and
                    snapshot["submit_version"] == data.version + 1 and same_submission(snapshot, data.claim, digest)):
                return dict(detail(db, row), client_id=str(data.claim.client_id))
            raise HTTPException(409, "Submission key already used for a different claim")
        if row["version"] != data.version:
            raise HTTPException(409, "Claim changed. Refresh before resubmitting.")
        if row["status"] != "Returned":
            raise HTTPException(409, "Only returned claims can be resubmitted")
        validate_hire_claim(db, data.claim, actor, claim)
        cycle = current_cycle(db, claim)["cycle"] + 1
        route = submission_route(data.claim, actor)
        save_submission(db, claim, cycle, data.claim, payload, digest, data.version + 1, actor)
        db.execute("UPDATE claims SET client_id=?,digest=?,details=?,amount=?,status='Submitted',reviewer=?,version=version+1 WHERE id=?",
                   (str(data.claim.client_id), digest, payload, data.claim.days * data.claim.rate_paise, route[0], claim))
        db.execute("DELETE FROM claim_allocations WHERE claim=?", (claim,))
        db.execute("INSERT INTO events(claim,version,actor,action) VALUES(?,?,?,'Resubmit')", (claim, data.version + 1, actor["id"]))
        db.execute("INSERT INTO claim_event_details VALUES(?,?,?,'')", (claim, data.version + 1, cycle))
        return detail(db, db.execute("SELECT * FROM claims WHERE id=?", (claim,)).fetchone())


CostHead = Literal["Site overhead", "Material", "Direct labor", "Subcontract labor"]


class Decision(BaseModel):
    version: int = Field(strict=True, ge=1, le=9223372036854775807)
    action: Literal["Approve", "Mark payable", "Pay", "Return", "Reject", "Cancel"]
    payment_date: Optional[date] = None
    reference: str = Field(default="", max_length=100)
    reason: str = Field(default="", max_length=1000)
    cost_head: Optional[CostHead] = None


@app.post("/v1/claims/{claim}/decision")
def decide(data: Decision, claim: int = ApiPath(ge=1, le=9223372036854775807), actor=Depends(current_actor)):
    with transaction() as db:
        row = scoped_claim(db, claim, actor)
        if not row:
            raise HTTPException(404)
        reference = data.reference.strip()
        if row["owner"] == actor["id"] and data.action != "Cancel":
            raise HTTPException(403, "Claimants cannot approve or pay their own expenses")
        if row["status"] == "Paid" and actor["role"] == "headoffice" and data.action == "Pay":
            payment = db.execute("SELECT * FROM payments WHERE claim=?", (claim,)).fetchone()
            if (payment["paid_on"], payment["reference"]) == (str(data.payment_date), reference):
                return detail(db, row)
        if row["version"] != data.version:
            raise HTTPException(409, "Claim changed. Refresh before deciding.")
        status = row["status"]
        cycle = current_cycle(db, claim)
        if data.action == "Cancel":
            if row["owner"] != actor["id"]:
                raise HTTPException(403, "Only the claimant can cancel an expense")
            if status not in ("Submitted", "Returned", "Approved", "Payable"):
                raise HTTPException(409, "Only open unpaid expenses can be cancelled")
            status, reviewer = "Cancelled", None
        else:
            if row["reviewer"] != actor["role"]:
                raise HTTPException(403, "This decision belongs to another reviewer")
            if status in ("Submitted", "Approved", "Payable") and data.action in ("Return", "Reject"):
                if not data.reason.strip():
                    raise HTTPException(422, "Enter a reason for returning or rejecting the expense")
                status, reviewer = ("Returned" if data.action == "Return" else "Rejected"), None
            elif status == "Submitted" and data.action == "Approve":
                route = json.loads(cycle["route"])
                if actor["role"] == route[-1]:
                    status, reviewer = "Approved", "headoffice"
                else:
                    reviewer = route[route.index(actor["role"]) + 1]
            elif status == "Approved" and data.action == "Mark payable":
                details = json.loads(row["details"])
                head = default_head(details.get("category", "Allowance"))
                if head is None:
                    if data.cost_head is None:
                        raise HTTPException(422, "Head Office must select a cost head for Other expenses")
                    head = data.cost_head
                elif data.cost_head is not None and data.cost_head != head:
                    raise HTTPException(422, "This expense category has a fixed cost head")
                db.execute("INSERT OR REPLACE INTO claim_allocations VALUES(?,?,?,?)", (claim, head, actor["id"], data.version + 1))
                db.execute("INSERT INTO claim_allocation_history VALUES(?,?,?,?,?)",
                           (claim, data.version + 1, cycle["cycle"], head, actor["id"]))
                status, reviewer = "Payable", "headoffice"
            elif status == "Payable" and data.action == "Pay":
                if not data.payment_date or not reference:
                    raise HTTPException(422, "Enter payment date and reference")
                details = json.loads(row["details"])
                allocation = db.execute("SELECT head FROM claim_allocations WHERE claim=?", (claim,)).fetchone()
                head = allocation["head"] if allocation else default_head(details.get("category", "Allowance"))
                if head is None:
                    raise HTTPException(409, "Head Office must authorize a cost allocation before payment")
                db.execute("INSERT INTO payments VALUES(?,?,?)", (claim, str(data.payment_date), reference))
                db.execute("INSERT INTO postings VALUES(?,?,?,?,?)", (claim, details["project"], details["building"], head, row["amount"]))
                status, reviewer = "Paid", None
            else:
                raise HTTPException(409, "Action is unavailable at this stage")
        db.execute("UPDATE claims SET status=?,reviewer=?,version=version+1 WHERE id=?", (status, reviewer, claim))
        db.execute("INSERT INTO events(claim,version,actor,action) VALUES(?,?,?,?)", (claim, data.version + 1, actor["id"], data.action))
        db.execute("INSERT INTO claim_event_details VALUES(?,?,?,?)", (claim, data.version + 1, cycle["cycle"], data.reason.strip()))
        return detail(db, db.execute("SELECT * FROM claims WHERE id=?", (claim,)).fetchone())


@app.get("/v1/comparison")
def comparison(project: str = PROJECT, building: str = BUILDING, actor=Depends(current_actor)):
    with transaction() as db:
        require_location(db, actor, project, building)
        row = db.execute("SELECT COUNT(*) AS postings, COALESCE(SUM(amount),0) AS actual_paise "
                         "FROM postings WHERE project=? AND building=? AND head='Site overhead'", (project, building)).fetchone()
        return dict(row, project=project, building=building, cost_head="Site overhead", quoted_paise=0)


install_commercial(app, transaction, current_actor, project_exists, get_project_settings)

install_operations(app, transaction, current_actor, require_location, get_project_settings)

install_materials(app, transaction, current_actor, require_location, get_project_settings)

install_tools(app, transaction, current_actor, require_location)

install_subcontracts(app, transaction, current_actor, require_location, get_project_settings)

install_cost_report(app, transaction, current_actor, require_location, get_project_settings)

install_customer_measurements(app, transaction, current_actor, require_location, get_project_settings)
