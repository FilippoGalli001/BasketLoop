/// Monday Brief REST API, spec-first (%REST): compiling this class generates MondayBrief.API.disp; the code is in
/// MondayBrief.API.impl. Web application /api/mondaybrief/v1 (MondayBrief.Setup.Install). The spec is served at
/// GET /api/mondaybrief/v1/_spec. OpenAPI 2.0, the version %REST accepts in IRIS 2026.1.
Class MondayBrief.API.spec Extends %REST.Spec [ ProcedureBlock ]
{

XData OpenAPI [ MimeType = application/json ]
{
{
  "swagger": "2.0",
  "info": {
    "title": "Monday Brief API",
    "description": "Next-expiring lot, reservations and pick list for the CrunchCo warehouse on InterSystems Supply Chain Orchestrator. Dates and times follow the business clock (Monday 14 Dec 2026 07:30 by default), not the system date.",
    "version": "1.0.0"
  },
  "basePath": "/api/mondaybrief/v1",
  "externalDocs": {"description": "Monday Brief page", "url": "/brief/"},
  "schemes": ["http", "https"],
  "consumes": ["application/json"],
  "produces": ["application/json"],
  "securityDefinitions": {"basicAuth": {"type": "basic"}},
  "security": [{"basicAuth": []}],
  "paths": {
    "/lots/next": {
      "get": {
        "operationId": "GetNextLot",
        "summary": "The in-stock lot of an item that expires next and can still ship",
        "description": "Lots in order of expiration date. Returns the first one with quantity, not in clearance, with more than 21 days of shelf life at the ship date and with free units (quantity minus reserved). Every lot before it is listed in skippedLots with its reason. Read only.",
        "parameters": [
          {"name": "item", "in": "query", "required": true, "type": "string", "description": "Item (component) id, for example PART004", "x-example": "PART004"},
          {"name": "shipDate", "in": "query", "required": false, "type": "string", "description": "Ship date YYYY-MM-DD, not before the business date; default the business clock", "x-example": "2026-12-14"}
        ],
        "responses": {
          "200": {"description": "The next lot (lot is null if no lot can ship) and the lots skipped before it", "schema": {"$ref": "#/definitions/NextLot"}},
          "400": {"description": "Missing or invalid parameter", "schema": {"$ref": "#/definitions/Error"}},
          "404": {"description": "Unknown item", "schema": {"$ref": "#/definitions/Error"}}
        }
      }
    },
    "/reservations": {
      "post": {
        "operationId": "CreateReservation",
        "summary": "Reserve a whole basket for an open order line",
        "description": "Reserves every BOM component of the line from the free shippable stock, first-expiring lots first, in one transaction. Nothing is written if a component is short.",
        "parameters": [
          {"name": "body", "in": "body", "required": true, "schema": {"$ref": "#/definitions/ReservationRequest"}}
        ],
        "responses": {
          "201": {"description": "Reserved", "schema": {"$ref": "#/definitions/Reservation"}},
          "400": {"description": "Missing salesOrderLineId", "schema": {"$ref": "#/definitions/Error"}},
          "404": {"description": "Unknown order line", "schema": {"$ref": "#/definitions/Error"}},
          "409": {"description": "Not reservable (component short, line already reserved, or order not open)", "schema": {"$ref": "#/definitions/Error"}}
        }
      }
    },
    "/reservations/{salesOrderLineId}": {
      "delete": {
        "operationId": "ReleaseReservation",
        "summary": "Release the reservation of an order line",
        "parameters": [
          {"name": "salesOrderLineId", "in": "path", "required": true, "type": "string"}
        ],
        "responses": {
          "200": {"description": "Released", "schema": {"$ref": "#/definitions/Reservation"}},
          "404": {"description": "No active reservation for this line", "schema": {"$ref": "#/definitions/Error"}}
        }
      }
    },
    "/brief": {
      "get": {
        "operationId": "GetBrief",
        "summary": "Everything the Monday Brief page shows",
        "description": "Business clock, snapshot date, weather mode, the top KPIs (exact value and the value SCO shows) and one card per decision of Sam (the latest issue of each issue KPI, with root cause, impact, options and, for Scenario Analysis, the impacts of each option).",
        "responses": {"200": {"description": "The brief"}}
      }
    },
    "/decisions/{issueId}": {
      "post": {
        "operationId": "Decide",
        "summary": "Sam picks an option on an issue",
        "description": "Calls SCO's completeissueworkflow: SCO resumes the analysis, which applies the option and closes the issue.",
        "parameters": [
          {"name": "issueId", "in": "path", "required": true, "type": "string"},
          {"name": "body", "in": "body", "required": true, "schema": {"type": "object", "required": ["option"], "properties": {"option": {"type": "string"}}}}
        ],
        "responses": {
          "202": {"description": "Accepted by SCO"},
          "400": {"description": "Missing option", "schema": {"$ref": "#/definitions/Error"}},
          "409": {"description": "SCO refused (issue not waiting for Sam)", "schema": {"$ref": "#/definitions/Error"}}
        }
      }
    },
    "/reset": {
      "post": {
        "operationId": "ResetDemo",
        "summary": "Reset demo: the data as after the install, Monday 07:30, the four issues again",
        "responses": {"200": {"description": "What was undone"}}
      }
    },
    "/weather": {
      "post": {
        "operationId": "SetWeather",
        "summary": "Switch the weather mode (replay, historical, live); the weather service fetches right away",
        "parameters": [
          {"name": "body", "in": "body", "required": true, "schema": {"type": "object", "required": ["mode"], "properties": {"mode": {"type": "string", "enum": ["replay", "historical", "live"]}}}}
        ],
        "responses": {
          "200": {"description": "Mode set"},
          "400": {"description": "Unknown mode", "schema": {"$ref": "#/definitions/Error"}}
        }
      }
    },
    "/_spec": {
      "get": {
        "operationId": "GetSpec",
        "summary": "This OpenAPI 2.0 specification",
        "responses": {"200": {"description": "The specification"}}
      }
    },
    "/picklist": {
      "get": {
        "operationId": "GetPickList",
        "summary": "Today's pick list",
        "description": "Active reservations: lots leaving the 21-day window before the next pick first, then by pick-by time. lines has one row per order line and component; lots has the same list by lot, as the team picks it from the shelf.",
        "responses": {
          "200": {"description": "Pick list", "schema": {"$ref": "#/definitions/PickList"}}
        }
      }
    }
  },
  "definitions": {
    "Lot": {
      "type": "object",
      "properties": {
        "lotId": {"type": "string"},
        "expirationDate": {"type": "string"},
        "quantity": {"type": "number"},
        "reserved": {"type": "number"},
        "free": {"type": "number"},
        "siteLocationId": {"type": "string"},
        "daysOfShelfLife": {"type": "number", "description": "At the ship date"},
        "pickBy": {"type": "string", "description": "Last time it can ship with 21 days of shelf life"}
      }
    },
    "SkippedLot": {
      "type": "object",
      "properties": {
        "lotId": {"type": "string"},
        "expirationDate": {"type": "string"},
        "quantity": {"type": "number"},
        "reserved": {"type": "number"},
        "free": {"type": "number"},
        "reason": {"type": "string", "enum": ["ZERO_QUANTITY", "EXPIRED", "UNDER_21_DAYS", "CLEARANCE", "FULLY_RESERVED"]}
      }
    },
    "NextLot": {
      "type": "object",
      "properties": {
        "item": {"type": "string"},
        "itemName": {"type": "string"},
        "referenceTime": {"type": "string", "description": "Ship date at the time of day of the business clock"},
        "minShelfLifeDays": {"type": "integer"},
        "lot": {"$ref": "#/definitions/Lot"},
        "skippedLots": {"type": "array", "items": {"$ref": "#/definitions/SkippedLot"}}
      }
    },
    "ReservationRequest": {
      "type": "object",
      "required": ["salesOrderLineId"],
      "properties": {"salesOrderLineId": {"type": "string"}}
    },
    "Reservation": {
      "type": "object",
      "properties": {
        "salesOrderLineId": {"type": "string"},
        "status": {"type": "string"},
        "components": {"type": "array", "items": {"type": "object", "properties": {
          "componentId": {"type": "string"}, "lotId": {"type": "string"}, "quantity": {"type": "number"}, "pickBy": {"type": "string"}}}}
      }
    },
    "PickList": {
      "type": "object",
      "properties": {
        "referenceTime": {"type": "string"},
        "count": {"type": "integer"},
        "lots": {"type": "array", "items": {"type": "object", "properties": {
          "lotId": {"type": "string"}, "componentId": {"type": "string"}, "componentName": {"type": "string"},
          "pickBy": {"type": "string"}, "lotAtRisk": {"type": "boolean"}, "units": {"type": "number"},
          "orderLines": {"type": "integer"}, "baskets": {"type": "object", "description": "Order lines per basket"},
          "decisions": {"type": "array", "items": {"type": "string"}}}}},
        "lines": {"type": "array", "items": {"type": "object", "properties": {
          "lotId": {"type": "string"}, "componentId": {"type": "string"}, "componentName": {"type": "string"},
          "quantity": {"type": "number"}, "pickBy": {"type": "string"}, "lotAtRisk": {"type": "boolean"},
          "salesOrderId": {"type": "string"}, "salesOrderLineId": {"type": "string"}, "basketId": {"type": "string"},
          "decisionType": {"type": "string"}, "decisionId": {"type": "string"}}}}
      }
    },
    "Error": {
      "type": "object",
      "properties": {"error": {"type": "string"}}
    }
  }
}
}

}
