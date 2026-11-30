// Copyright (c) 2026 WSO2 LLC. (http://www.wso2.org).
//
// WSO2 LLC. licenses this file to you under the Apache License,
// Version 2.0 (the "License"); you may not use this file except
// in compliance with the License.
// You may obtain a copy of the License at
//
// http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing,
// software distributed under the License is distributed on an
// "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY
// KIND, either express or implied.  See the License for the
// specific language governing permissions and limitations
// under the License.

// Event-integration metrics for the operations that deliver a message or place a call (event egress).
// Hand-written: the regeneration rewrites only `modules/oas`.

import ballerina/log;
import ballerina/observe;

const METRIC_EVENTS = "event_total";
const METRIC_EVENTS_DESC = "Events finishing each stage of their lifecycle";
const METRIC_EVENT_BYTES_TRANSFERRED = "event_bytes_transferred_total";
const METRIC_EVENT_BYTES_TRANSFERRED_DESC = "Total payload bytes moved";

const TAG_SERVER_ADDRESS = "server.address";
const TAG_SERVER_PORT = "server.port";

const TAG_MODULE = "module";
const TAG_PROTOCOL = "protocol";
const TAG_TYPE = "type";
const TAG_DIRECTION = "direction";

const TAG_DESTINATION_TEMPLATE = "destination.template";
const TAG_DESTINATION_KIND = "destination.kind";
const TAG_CONSUMER_GROUP = "consumer.group";
const TAG_DESTINATION_PARTITION = "destination.partition";

const TAG_EVENT_STAGE = "event.stage";
const TAG_EVENT_OUTCOME = "event.outcome";
const TAG_EVENT_OUTCOME_REASON = "event.outcome_reason";
const TAG_HANDLER_NAME = "handler.name";
const TAG_EVENT_TYPE = "event.type";
const TAG_EVENT_BACKFILL = "event.backfill";

const TAG_EVENT_ID = "event.id";
const TAG_EVENT_SIZE = "event.size";

const NONE = "none";

const MODULE_TWILIO = "twilio";
const PROTOCOL_HTTP_API = "http_api";
const TYPE_CLIENT = "client";
const DESTINATION_KIND_ENDPOINT = "endpoint";
const EVENT_TYPE_MESSAGE = "message";
const EVENT_TYPE_NOTIFICATION = "notification";
const DIRECTION_OUTBOUND = "outbound";
const STAGE_PUBLISHED = "published";
const OUTCOME_SUCCESS = "success";
const OUTCOME_FAILURE = "failure";

const SCHEME_HTTPS = "https";
const SCHEME_HTTP = "http";
const PORT_HTTPS = "443";
const PORT_HTTP = "80";

// Paths of the publishing operations in the Twilio OpenAPI specification
const TEMPLATE_MESSAGES = "/2010-04-01/Accounts/{AccountSid}/Messages.json";
const TEMPLATE_CALLS = "/2010-04-01/Accounts/{AccountSid}/Calls.json";
const TEMPLATE_PARTICIPANTS = "/2010-04-01/Accounts/{AccountSid}/Conferences/{ConferenceSid}/Participants.json";
const TEMPLATE_USER_DEFINED_MESSAGES = "/2010-04-01/Accounts/{AccountSid}/Calls/{CallSid}/UserDefinedMessages.json";

type EventEndpoint record {|
    string serverAddress;
    string serverPort;
|};

type PublishOperation record {|
    string template;
    string eventType;
    string idField = "sid";
|};

final readonly & PublishOperation PUBLISH_MESSAGE = {template: TEMPLATE_MESSAGES, eventType: EVENT_TYPE_MESSAGE};

final readonly & PublishOperation PUBLISH_CALL = {template: TEMPLATE_CALLS, eventType: EVENT_TYPE_NOTIFICATION};

// A participant has no `sid` of its own; it is identified by the SID of its call
final readonly & PublishOperation PUBLISH_PARTICIPANT = {
    template: TEMPLATE_PARTICIPANTS,
    eventType: EVENT_TYPE_NOTIFICATION,
    idField: "call_sid"
};

final readonly & PublishOperation PUBLISH_USER_DEFINED_MESSAGE = {
    template: TEMPLATE_USER_DEFINED_MESSAGES,
    eventType: EVENT_TYPE_MESSAGE
};

// User information is dropped so that credentials embedded in the URL never reach a tag
isolated function resolveEventEndpoint(string serviceUrl) returns readonly & EventEndpoint {
    string url = serviceUrl.trim();
    string scheme = "";
    int? schemeEnd = url.indexOf("://");
    if schemeEnd is int {
        scheme = url.substring(0, schemeEnd).toLowerAscii();
        url = url.substring(schemeEnd + 3);
    }
    int authorityEnd = url.length();
    foreach string delimiter in ["/", "?", "#"] {
        int? index = url.indexOf(delimiter);
        if index is int && index < authorityEnd {
            authorityEnd = index;
        }
    }
    string authority = url.substring(0, authorityEnd);
    int? userInfoEnd = authority.lastIndexOf("@");
    if userInfoEnd is int {
        authority = authority.substring(userInfoEnd + 1);
    }
    string host = authority;
    string? port = ();
    if authority.startsWith("[") {
        int? bracketEnd = authority.indexOf("]");
        if bracketEnd is int {
            host = authority.substring(1, bracketEnd);
            string rest = authority.substring(bracketEnd + 1);
            if rest.startsWith(":") && rest.length() > 1 {
                port = rest.substring(1);
            }
        }
    } else {
        int? portStart = authority.lastIndexOf(":");
        if portStart is int {
            host = authority.substring(0, portStart);
            string portValue = authority.substring(portStart + 1);
            if portValue.length() > 0 {
                port = portValue;
            }
        }
    }
    if port is () {
        port = defaultPort(scheme);
    }
    return {
        serverAddress: host.length() > 0 ? host.toLowerAscii() : NONE,
        serverPort: port is string && isPort(port) ? port : NONE
    };
}

isolated function defaultPort(string scheme) returns string? {
    if scheme == SCHEME_HTTPS {
        return PORT_HTTPS;
    }
    if scheme == SCHEME_HTTP {
        return PORT_HTTP;
    }
    return ();
}

isolated function isPort(string value) returns boolean {
    int|error port = int:fromString(value);
    return port is int && port > 0 && port <= 65535;
}

isolated function publishOutcome(anydata|error result) returns string =>
    result is error ? OUTCOME_FAILURE : OUTCOME_SUCCESS;

// Every `event_total` key is always present, with `none` where it does not apply to a sink
isolated function eventTotalTags(EventEndpoint endpoint, PublishOperation operation, string outcome)
        returns map<string> {
    map<string> tags = destinationTags(endpoint, operation);
    tags[TAG_CONSUMER_GROUP] = NONE;
    tags[TAG_DESTINATION_PARTITION] = NONE;
    tags[TAG_EVENT_STAGE] = STAGE_PUBLISHED;
    tags[TAG_EVENT_OUTCOME] = outcome;
    tags[TAG_EVENT_OUTCOME_REASON] = NONE;
    tags[TAG_HANDLER_NAME] = NONE;
    tags[TAG_EVENT_TYPE] = operation.eventType;
    tags[TAG_EVENT_BACKFILL] = NONE;
    return tags;
}

isolated function bytesTransferredTags(EventEndpoint endpoint, PublishOperation operation) returns map<string> {
    map<string> tags = destinationTags(endpoint, operation);
    tags[TAG_DIRECTION] = DIRECTION_OUTBOUND;
    return tags;
}

isolated function destinationTags(EventEndpoint endpoint, PublishOperation operation) returns map<string> => {
    [TAG_MODULE]: MODULE_TWILIO,
    [TAG_PROTOCOL]: PROTOCOL_HTTP_API,
    [TAG_TYPE]: TYPE_CLIENT,
    [TAG_SERVER_ADDRESS]: endpoint.serverAddress,
    [TAG_SERVER_PORT]: endpoint.serverPort,
    [TAG_DESTINATION_TEMPLATE]: operation.template,
    [TAG_DESTINATION_KIND]: DESTINATION_KIND_ENDPOINT
};

// No `host` tag: reading the host name needs Java interop, which would make the package platform specific
isolated function runtimeContextTags(PublishOperation operation) returns map<string> => {
    [TAG_MODULE]: MODULE_TWILIO,
    [TAG_PROTOCOL]: PROTOCOL_HTTP_API,
    [TAG_TYPE]: TYPE_CLIENT,
    [TAG_DESTINATION_TEMPLATE]: operation.template
};

// Same serializer as the generated client, so the count matches the bytes sent
isolated function requestBodySize(record {|anydata...;|} payload) returns int =>
    createFormURLEncodedRequestBody(payload).toBytes().length();

isolated function resourceSid(anydata|error result, string idField = "sid") returns string? {
    if result is map<anydata> {
        anydata sid = result[idField];
        if sid is string && sid.length() > 0 {
            return sid;
        }
    }
    return ();
}

isolated function observePublish(EventEndpoint endpoint, PublishOperation operation, record {|anydata...;|} payload,
        anydata|error result) {
    boolean metricsEnabled = observe:isMetricsEnabled();
    boolean tracingEnabled = observe:isTracingEnabled();
    if !metricsEnabled && !tracingEnabled {
        return;
    }
    int|error size = trap requestBodySize(payload);
    if metricsEnabled {
        string outcome = publishOutcome(result);
        logFailure("event stage metric", trap incrementCounter(METRIC_EVENTS, METRIC_EVENTS_DESC,
                eventTotalTags(endpoint, operation, outcome), 1));
        if outcome == OUTCOME_SUCCESS && size is int && size > 0 {
            logFailure("bytes transferred metric", trap incrementCounter(METRIC_EVENT_BYTES_TRANSFERRED,
                    METRIC_EVENT_BYTES_TRANSFERRED_DESC, bytesTransferredTags(endpoint, operation), size));
        }
        foreach [string, string] [key, value] in runtimeContextTags(operation).entries() {
            logFailure("runtime metric tag", trap observe:addTagToMetrics(key, value));
        }
    }
    if tracingEnabled {
        foreach [string, string] [key, value] in runtimeContextTags(operation).entries() {
            logFailure("span tag", trap observe:addTagToSpan(key, value));
        }
        string? sid = resourceSid(result, operation.idField);
        if sid is string {
            logFailure("span tag", trap observe:addTagToSpan(TAG_EVENT_ID, sid));
        }
        if size is int {
            logFailure("span tag", trap observe:addTagToSpan(TAG_EVENT_SIZE, size.toString()));
        }
    }
}

isolated function logFailure(string what, error? result) {
    if result is error {
        log:printDebug("Failed to report the Twilio " + what, 'error = result);
    }
}

isolated function incrementCounter(string name, string description, map<string> tags, int amount) {
    observe:Counter counter = new (name, description, tags);
    // Returns the counter already registered under the same name and tags, if any
    error? registered = counter.register();
    if registered is () {
        counter.increment(amount);
    }
}
