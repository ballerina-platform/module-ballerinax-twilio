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

import ballerina/http;
import ballerina/test;

@test:Config {groups: ["observability"]}
function testResolveEventEndpointDefaultServiceUrl() {
    EventEndpoint endpoint = resolveEventEndpoint("https://api.twilio.com");
    test:assertEquals(endpoint, {serverAddress: "api.twilio.com", serverPort: "443"});
}

@test:Config {groups: ["observability"]}
function testResolveEventEndpointWithPortAndPath() {
    test:assertEquals(resolveEventEndpoint("http://localhost:9090/"), {serverAddress: "localhost", serverPort: "9090"});
    test:assertEquals(resolveEventEndpoint("HTTPS://API.Twilio.com/2010-04-01?x=1"),
            {serverAddress: "api.twilio.com", serverPort: "443"});
    test:assertEquals(resolveEventEndpoint("http://example.com#fragment"),
            {serverAddress: "example.com", serverPort: "80"});
}

@test:Config {groups: ["observability"]}
function testResolveEventEndpointDropsUserInfo() {
    EventEndpoint endpoint = resolveEventEndpoint("https://ACxxxxxxxx:secret-token@api.twilio.com:8443/path");
    test:assertEquals(endpoint, {serverAddress: "api.twilio.com", serverPort: "8443"});
}

@test:Config {groups: ["observability"]}
function testResolveEventEndpointIpv6() {
    test:assertEquals(resolveEventEndpoint("https://[::1]:8443"), {serverAddress: "::1", serverPort: "8443"});
    test:assertEquals(resolveEventEndpoint("http://[fe80::1]/"), {serverAddress: "fe80::1", serverPort: "80"});
}

@test:Config {groups: ["observability"]}
function testResolveEventEndpointUnknownParts() {
    test:assertEquals(resolveEventEndpoint("api.twilio.com"), {serverAddress: "api.twilio.com", serverPort: "none"});
    test:assertEquals(resolveEventEndpoint("https://api.twilio.com:http"),
            {serverAddress: "api.twilio.com", serverPort: "none"});
    test:assertEquals(resolveEventEndpoint(""), {serverAddress: "none", serverPort: "none"});
}

@test:Config {groups: ["observability"]}
function testPublishOutcome() {
    test:assertEquals(publishOutcome({sid: "SM00000000000000000000000000000000"}), "success");
    test:assertEquals(publishOutcome(error("failed")), "failure");
    http:ClientError clientError = error http:ClientRequestError("Bad request", statusCode = 400, headers = {},
            body = ());
    test:assertEquals(publishOutcome(clientError), "failure");
}

@test:Config {groups: ["observability"]}
function testEventTotalTags() {
    map<string> tags = eventTotalTags({serverAddress: "api.twilio.com", serverPort: "443"}, PUBLISH_MESSAGE, "success");
    test:assertEquals(tags, {
        "module": "twilio",
        "protocol": "http_api",
        "type": "client",
        "server.address": "api.twilio.com",
        "server.port": "443",
        "destination.template": "/2010-04-01/Accounts/{AccountSid}/Messages.json",
        "destination.kind": "endpoint",
        "consumer.group": "none",
        "destination.partition": "none",
        "event.stage": "published",
        "event.outcome": "success",
        "event.outcome_reason": "none",
        "handler.name": "none",
        "event.type": "message",
        "event.backfill": "none"
    });
}

@test:Config {groups: ["observability"]}
function testEventTotalTagsHaveTheSameKeysForEveryOutcome() {
    EventEndpoint endpoint = {serverAddress: "api.twilio.com", serverPort: "443"};
    test:assertEquals(eventTotalTags(endpoint, PUBLISH_CALL, "failure").keys().sort(),
            eventTotalTags(endpoint, PUBLISH_MESSAGE, "success").keys().sort());
    test:assertEquals(eventTotalTags(endpoint, PUBLISH_CALL, "failure")["event.type"], "notification");
}

@test:Config {groups: ["observability"]}
function testBytesTransferredTags() {
    map<string> tags = bytesTransferredTags({serverAddress: "api.twilio.com", serverPort: "443"}, PUBLISH_CALL);
    test:assertEquals(tags, {
        "module": "twilio",
        "protocol": "http_api",
        "type": "client",
        "server.address": "api.twilio.com",
        "server.port": "443",
        "destination.template": "/2010-04-01/Accounts/{AccountSid}/Calls.json",
        "destination.kind": "endpoint",
        "direction": "outbound"
    });
}

@test:Config {groups: ["observability"]}
function testRuntimeContextTags() {
    test:assertEquals(runtimeContextTags(PUBLISH_USER_DEFINED_MESSAGE), {
        "module": "twilio",
        "protocol": "http_api",
        "type": "client",
        "destination.template": "/2010-04-01/Accounts/{AccountSid}/Calls/{CallSid}/UserDefinedMessages.json"
    });
}

@test:Config {groups: ["observability"]}
function testDestinationTemplatesAreTemplated() {
    PublishOperation[] operations = [PUBLISH_MESSAGE, PUBLISH_CALL, PUBLISH_PARTICIPANT, PUBLISH_USER_DEFINED_MESSAGE];
    foreach PublishOperation operation in operations {
        test:assertTrue(operation.template.startsWith("/2010-04-01/Accounts/{AccountSid}/"), operation.template);
        test:assertFalse(operation.template.includes("AC"), operation.template);
    }
    test:assertEquals(PUBLISH_PARTICIPANT.template,
            "/2010-04-01/Accounts/{AccountSid}/Conferences/{ConferenceSid}/Participants.json");
}

@test:Config {groups: ["observability"]}
function testNoTagCarriesPayloadOrCredentials() {
    string accountSidValue = "ACtestaccountsidplaceholder";
    string phone = "+15551234567";
    EventEndpoint endpoint = resolveEventEndpoint(string `https://${accountSidValue}:token@api.twilio.com`);
    map<string>[] tagSets = [
        eventTotalTags(endpoint, PUBLISH_MESSAGE, "success"),
        bytesTransferredTags(endpoint, PUBLISH_MESSAGE),
        runtimeContextTags(PUBLISH_MESSAGE)
    ];
    foreach map<string> tags in tagSets {
        foreach string value in tags {
            test:assertFalse(value.includes(accountSidValue), value);
            test:assertFalse(value.includes("token"), value);
            test:assertFalse(value.includes(phone), value);
        }
    }
}

@test:Config {groups: ["observability"]}
function testRequestBodySize() {
    CreateMessageRequest payload = {To: "+15551234567", From: "+15557654321", Body: "Hello Ballerina"};
    string expected = "To=%2B15551234567&From=%2B15557654321&Body=Hello%20Ballerina";
    test:assertEquals(requestBodySize(payload), expected.length());
}

@test:Config {groups: ["observability"]}
function testResourceSid() {
    test:assertEquals(resourceSid({sid: "SM00000000000000000000000000000000", body: "hi"}),
            "SM00000000000000000000000000000000");
    test:assertEquals(resourceSid({body: "hi"}), ());
    test:assertEquals(resourceSid({sid: ()}), ());
    test:assertEquals(resourceSid({sid: ""}), ());
    test:assertEquals(resourceSid(error("failed")), ());
}

@test:Config {groups: ["observability"]}
function testParticipantResourceSidIsTheCallSid() {
    ConferenceParticipant participant = {
        call_sid: "CA00000000000000000000000000000000",
        conference_sid: "CF00000000000000000000000000000000"
    };
    test:assertEquals(resourceSid(participant, PUBLISH_PARTICIPANT.idField), "CA00000000000000000000000000000000");
    test:assertEquals(resourceSid({sid: "CA00000000000000000000000000000000"}, PUBLISH_PARTICIPANT.idField), ());
}

@test:Config {groups: ["observability"]}
function testObservePublishIsANoOpWhenObservabilityIsDisabled() {
    CreateMessageRequest payload = {To: "+15551234567", From: "+15557654321", Body: "Hello Ballerina"};
    observePublish({serverAddress: "api.twilio.com", serverPort: "443"}, PUBLISH_MESSAGE, payload,
            {sid: "SM00000000000000000000000000000000"});
    observePublish({serverAddress: "api.twilio.com", serverPort: "443"}, PUBLISH_MESSAGE, payload, error("failed"));
}
