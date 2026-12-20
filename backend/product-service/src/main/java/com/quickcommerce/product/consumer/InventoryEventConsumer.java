package com.quickcommerce.product.consumer;

import com.quickcommerce.product.event.InventoryOutEvent;
import com.quickcommerce.product.event.InventoryRestockEvent;
import com.quickcommerce.product.repository.ProductRepository;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.kafka.annotation.KafkaListener;
import org.springframework.stereotype.Component;

@Slf4j
@Component
@RequiredArgsConstructor
public class InventoryEventConsumer {

    private final ProductRepository productRepository;

    @KafkaListener(
        topics = "inventory.out",
        groupId = "product-service",
        containerFactory = "inventoryOutListenerFactory"
    )
    public void onInventoryOut(InventoryOutEvent event) {
        log.info("Received inventory.out event for productId={}", event.getProductId());
        productRepository.findByProductId(event.getProductId()).ifPresent(product -> {
            product.setIsOutOfStock(true);
            product.setIsAvailable(false);
            productRepository.save(product);
            log.info("Marked product {} as out-of-stock and unavailable", event.getProductId());
        });
    }

    @KafkaListener(
        topics = "inventory.restock",
        groupId = "product-service",
        containerFactory = "inventoryRestockListenerFactory"
    )
    public void onInventoryRestock(InventoryRestockEvent event) {
        log.info("Received inventory.restock event for productId={}", event.getProductId());
        productRepository.findByProductId(event.getProductId()).ifPresent(product -> {
            product.setIsOutOfStock(false);
            product.setIsAvailable(true);
            productRepository.save(product);
            log.info("Marked product {} as in-stock and available after restock", event.getProductId());
        });
    }
}
