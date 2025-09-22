package com.pm.patientservice.grpc;

import billing.BillingRequest;
import billing.BillingResponse;
import billing.BillingServiceGrpc;
import com.pm.patientservice.kafka.kafkaProducer;
import com.pm.patientservice.model.Patient;
import io.github.resilience4j.circuitbreaker.annotation.CircuitBreaker;
import io.github.resilience4j.retry.annotation.Retry;
import io.grpc.ManagedChannel;
import io.grpc.ManagedChannelBuilder;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;

@Service
public class BillingServiceGrpcClient {

    private static final Logger log = LoggerFactory.getLogger(BillingServiceGrpcClient.class);
    private final BillingServiceGrpc.BillingServiceBlockingStub billingServiceBlockingStub;
    private final kafkaProducer kafkaProducer;

    public  BillingServiceGrpcClient(
            @Value("${billing.service.address:localhost}")
    String address,
            @Value("${billing.service.grpc.port:9001}")
    int serverPort, kafkaProducer kafkaProducer){

        log.info("Connecting to Billing service GRPC server at {}:{}", address, serverPort);
        ManagedChannel managedChannel = ManagedChannelBuilder.forAddress(address, serverPort).usePlaintext().build();
        billingServiceBlockingStub = BillingServiceGrpc.newBlockingStub(managedChannel);
        this.kafkaProducer = kafkaProducer;
    }

    @CircuitBreaker(name = "billingService",fallbackMethod = "billingFallBack")
    @Retry(name="billingRetry")
    public BillingResponse createBillingAccount(String patientId, String name, String email){
        BillingRequest billingRequest = BillingRequest.newBuilder()
                .setPatientId(patientId).setName(name).setEmail(email).build();
        BillingResponse billingResponse = billingServiceBlockingStub.createBillingAccount(billingRequest);
        log.info("Received Billing Response from  Billing Service GRPC: {}", billingResponse);
        return billingResponse;

    }

    public  BillingResponse billingFallBack(String patientId, String name, String email,Throwable t){
        log.warn("[CIRCUIT BREAKER]: Billing Service is Unavailable. Triggered "+"fallback: {}",t.getMessage());
        kafkaProducer.sendBillingAccountEvent(patientId, name, email);
        return BillingResponse.newBuilder().setAccountId("")
                .setStatus("PENDING").build();
    }
}
