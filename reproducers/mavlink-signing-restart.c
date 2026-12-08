#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "development/mavlink.h"

static uint8_t parse_frame(const uint8_t *frame, size_t length,
                           mavlink_signing_t *signing,
                           mavlink_signing_streams_t *streams)
{
    mavlink_message_t rx_message = {0};
    mavlink_status_t rx_status = {0};
    mavlink_message_t parsed_message = {0};
    mavlink_status_t parsed_status = {0};
    uint8_t framing = MAVLINK_FRAMING_INCOMPLETE;

    rx_status.signing = signing;
    rx_status.signing_streams = streams;

    for (size_t i = 0; i < length; ++i) {
        framing = mavlink_frame_char_buffer(&rx_message, &rx_status, frame[i],
                                            &parsed_message, &parsed_status);
    }

    return framing;
}

static void init_signing(mavlink_signing_t *signing, uint64_t timestamp)
{
    memset(signing, 0, sizeof(*signing));
    memset(signing->secret_key, 42, sizeof(signing->secret_key));
    signing->timestamp = timestamp;
}

int main(void)
{
    mavlink_message_t message = {0};
    mavlink_status_t tx_status = {0};
    mavlink_signing_t tx_signing = {0};
    uint8_t frame[MAVLINK_MAX_PACKET_LEN] = {0};

    init_signing(&tx_signing, 1000);
    tx_signing.flags = MAVLINK_SIGNING_FLAG_SIGN_OUTGOING;
    tx_signing.link_id = 3;
    tx_status.signing = &tx_signing;

    const uint16_t packed_length = mavlink_msg_command_long_pack_status(
        42, 11, &tx_status, &message, 1, 1, MAV_CMD_REQUEST_MESSAGE,
        0, MAVLINK_MSG_ID_HEARTBEAT, 0, 0, 0, 0, 0, 0);
    assert(packed_length > 0);
    const uint16_t frame_length = mavlink_msg_to_send_buffer(frame, &message);
    assert(frame_length == packed_length);

    mavlink_signing_t live_signing = {0};
    mavlink_signing_streams_t live_streams = {0};
    init_signing(&live_signing, 900);
    assert(parse_frame(frame, frame_length, &live_signing, &live_streams) == MAVLINK_FRAMING_OK);
    assert(parse_frame(frame, frame_length, &live_signing, &live_streams) == MAVLINK_FRAMING_BAD_SIGNATURE);
    assert(live_signing.last_status == MAVLINK_SIGNING_STATUS_REPLAY);
    puts("live duplicate: rejected as replay");

    mavlink_signing_t restarted_signing = {0};
    mavlink_signing_streams_t restarted_streams = {0};
    init_signing(&restarted_signing, 900);
    assert(parse_frame(frame, frame_length, &restarted_signing, &restarted_streams) == MAVLINK_FRAMING_OK);
    puts("same frame after restart with stale persisted timestamp: accepted");

    mavlink_signing_t checkpointed_signing = {0};
    mavlink_signing_streams_t checkpointed_streams = {0};
    init_signing(&checkpointed_signing,
                 1000 + MAVLINK_SIGNING_TIMESTAMP_LIMIT * 100000ULL + 1);
    assert(parse_frame(frame, frame_length, &checkpointed_signing, &checkpointed_streams)
           == MAVLINK_FRAMING_BAD_SIGNATURE);
    assert(checkpointed_signing.last_status == MAVLINK_SIGNING_STATUS_OLD_TIMESTAMP);
    puts("frame older than persisted replay window: rejected");

    return 0;
}
