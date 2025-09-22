package com.pm.billingservice.kafka;

import billing.events.BillingAccountEvent;
import com.google.protobuf.InvalidProtocolBufferException;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.kafka.annotation.KafkaListener;
import org.springframework.stereotype.Service;

@Service
public class kafkaConsumer {


    private static final Logger log = LoggerFactory.getLogger(kafkaConsumer.class);

    @KafkaListener(topics = "billing-account",groupId = "billing-service")
    public void consumeEvent(byte []event){
        try {
            BillingAccountEvent billingAccountEvent = BillingAccountEvent.parseFrom(event);
            log.info("Received BillingAccount Event: [PatientId:{}, PatientName:{}, PatientEmail :{}]",billingAccountEvent.getPatientId(),billingAccountEvent.getName(),billingAccountEvent.getEmail());
        }
        catch (InvalidProtocolBufferException e){
         log.error("Error parsing BillingAccountEven {}",e.toString());
        }

    }

}
