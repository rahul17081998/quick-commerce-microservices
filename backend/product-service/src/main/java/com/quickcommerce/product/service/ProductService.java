package com.quickcommerce.product.service;

import com.quickcommerce.product.dto.request.CreateProductRequest;
import com.quickcommerce.product.dto.request.UpdateProductRequest;
import com.quickcommerce.product.dto.response.ProductResponse;
import com.quickcommerce.product.entity.Category;
import com.quickcommerce.product.entity.Product;
import com.quickcommerce.product.event.ProductCreatedEvent;
import com.quickcommerce.product.kafka.ProductEventPublisher;
import com.quickcommerce.product.repository.CategoryRepository;
import com.quickcommerce.product.repository.ProductRepository;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.PageImpl;
import org.springframework.data.domain.PageRequest;
import org.springframework.data.domain.Pageable;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;
import org.springframework.web.server.ResponseStatusException;

import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.UUID;

@Slf4j
@Service
@RequiredArgsConstructor
public class ProductService {

    private final ProductRepository productRepository;
    private final CategoryRepository categoryRepository;
    private final ProductEventPublisher eventPublisher;
    private final CloudinaryService cloudinaryService;

    public ProductResponse createProduct(CreateProductRequest req, String adminUserId) {
        if (productRepository.existsBySlug(req.getSlug())) {
            throw new ResponseStatusException(HttpStatus.CONFLICT, "Product with this slug already exists");
        }

        Category category = categoryRepository.findByCategoryId(req.getCategoryId())
                .orElseThrow(() -> new ResponseStatusException(HttpStatus.NOT_FOUND, "Category not found"));

        String brandName = null;
        // Brand lookup would go here when brand-service exists; for now just use brandId as name if provided
        if (req.getBrandId() != null) {
            brandName = req.getBrandId(); // placeholder until brand entity is added
        }

        double mrp = req.getMrp();
        double sellingPrice = req.getSellingPrice();
        if (sellingPrice > mrp) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "Selling price cannot exceed MRP");
        }
        int discountPercent = (int) Math.floor(((mrp - sellingPrice) / mrp) * 100);

        String productId = UUID.randomUUID().toString();
        Product product = Product.builder()
                .productId(productId)
                .name(req.getName())
                .slug(req.getSlug())
                .description(req.getDescription())
                .shortDescription(req.getShortDescription())
                .images(req.getImages())
                .thumbnailUrl(req.getImages().get(0))
                .categoryId(category.getCategoryId())
                .categoryName(category.getName())
                .categorySlug(category.getSlug())
                .brandId(req.getBrandId())
                .brandName(brandName)
                .mrp(mrp)
                .sellingPrice(sellingPrice)
                .discountPercent(discountPercent)
                .unit(req.getUnit())
                .weightInGrams(req.getWeightInGrams())
                .tags(req.getTags() != null ? req.getTags() : new ArrayList<>())
                .countryOfOrigin(req.getCountryOfOrigin())
                .expiryInfo(req.getExpiryInfo())
                .nutritionInfo(req.getNutritionInfo())
                .isFeatured(req.getIsFeatured() != null ? req.getIsFeatured() : false)
                .isAvailable(true)
                .avgRating(0.0)
                .reviewCount(0)
                .createdBy(adminUserId)
                .build();

        Product saved = productRepository.save(product);
        log.info("Created product: {} (id={})", saved.getName(), saved.getProductId());

        eventPublisher.publishProductCreated(ProductCreatedEvent.builder()
                .productId(saved.getProductId())
                .productName(saved.getName())
                .unit(saved.getUnit())
                .build());

        return ProductResponse.from(saved);
    }

    public ProductResponse updateProduct(String productId, UpdateProductRequest req) {
        Product product = productRepository.findByProductId(productId)
                .orElseThrow(() -> new ResponseStatusException(HttpStatus.NOT_FOUND, "Product not found"));

        if (req.getName() != null) product.setName(req.getName());
        if (req.getDescription() != null) product.setDescription(req.getDescription());
        if (req.getShortDescription() != null) product.setShortDescription(req.getShortDescription());
        if (req.getImages() != null && !req.getImages().isEmpty()) {
            // Delete old images from Cloudinary before replacing
            if (product.getImages() != null) {
                product.getImages().forEach(cloudinaryService::deleteImage);
            }
            product.setImages(req.getImages());
            product.setThumbnailUrl(req.getImages().get(0));
        }
        if (req.getCategoryId() != null) {
            Category category = categoryRepository.findByCategoryId(req.getCategoryId())
                    .orElseThrow(() -> new ResponseStatusException(HttpStatus.NOT_FOUND, "Category not found"));
            product.setCategoryId(category.getCategoryId());
            product.setCategoryName(category.getName());
            product.setCategorySlug(category.getSlug());
        }
        if (req.getBrandId() != null) product.setBrandId(req.getBrandId());
        if (req.getMrp() != null) product.setMrp(req.getMrp());
        if (req.getSellingPrice() != null) {
            double mrp = product.getMrp();
            double sp = req.getSellingPrice();
            if (sp > mrp) throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "Selling price cannot exceed MRP");
            product.setSellingPrice(sp);
            product.setDiscountPercent((int) Math.floor(((mrp - sp) / mrp) * 100));
        }
        if (req.getUnit() != null) product.setUnit(req.getUnit());
        if (req.getWeightInGrams() != null) product.setWeightInGrams(req.getWeightInGrams());
        if (req.getTags() != null) product.setTags(req.getTags());
        if (req.getCountryOfOrigin() != null) product.setCountryOfOrigin(req.getCountryOfOrigin());
        if (req.getExpiryInfo() != null) product.setExpiryInfo(req.getExpiryInfo());
        if (req.getNutritionInfo() != null) product.setNutritionInfo(req.getNutritionInfo());
        if (req.getIsFeatured() != null) product.setIsFeatured(req.getIsFeatured());

        Product saved = productRepository.save(product);
        log.info("Updated product: {}", productId);
        return ProductResponse.from(saved);
    }

    public void deleteProduct(String productId) {
        Product product = productRepository.findByProductId(productId)
                .orElseThrow(() -> new ResponseStatusException(HttpStatus.NOT_FOUND, "Product not found"));

        // Delete all product images from Cloudinary CDN
        if (product.getImages() != null) {
            product.getImages().forEach(cloudinaryService::deleteImage);
        }

        productRepository.delete(product);
        log.info("Deleted product: {}", productId);
    }

    public ProductResponse toggleAvailability(String productId) {
        Product product = productRepository.findByProductId(productId)
                .orElseThrow(() -> new ResponseStatusException(HttpStatus.NOT_FOUND, "Product not found"));

        boolean currentlyAvailable = Boolean.TRUE.equals(product.getIsAvailable());
        // Block toggling to available when inventory stock is 0
        if (!currentlyAvailable && Boolean.TRUE.equals(product.getIsOutOfStock())) {
            throw new ResponseStatusException(HttpStatus.CONFLICT,
                    "Cannot mark product as available — inventory stock is 0. Restock first.");
        }

        product.setIsAvailable(!currentlyAvailable);
        Product saved = productRepository.save(product);
        log.info("Toggled availability for product {} to {}", productId, saved.getIsAvailable());
        return ProductResponse.from(saved);
    }

    public Page<ProductResponse> listProducts(int page, int size, String sortBy, String sortDir) {
        List<Product> all = productRepository.findAllByOrderByCreatedAtDesc();
        Collections.shuffle(all);
        return toPage(all, page, size);
    }

    public Page<ProductResponse> listByCategory(String slug, int page, int size) {
        List<Product> all = productRepository.findByCategorySlug(slug);
        Collections.shuffle(all);
        return toPage(all, page, size);
    }

    public Page<ProductResponse> searchProducts(String query, int page, int size) {
        Pageable pageable = PageRequest.of(page, size);
        // Regex search enables partial/prefix matching (e.g. "oni" matches "onion")
        return productRepository.searchByNameRegex(query, pageable).map(ProductResponse::from);
    }

    public ProductResponse getProduct(String productId) {
        Product product = productRepository.findByProductId(productId)
                .orElseThrow(() -> new ResponseStatusException(HttpStatus.NOT_FOUND, "Product not found"));
        return ProductResponse.from(product);
    }

    public Page<ProductResponse> getFeaturedProducts(int page, int size) {
        List<Product> all = productRepository.findByIsFeaturedTrueAndIsAvailableTrue();
        Collections.shuffle(all);
        return toPage(all, page, size);
    }

    private Page<ProductResponse> toPage(List<Product> all, int page, int size) {
        int total = all.size();
        int from  = Math.min(page * size, total);
        int to    = Math.min(from + size, total);
        List<ProductResponse> slice = all.subList(from, to)
                .stream().map(ProductResponse::from).toList();
        return new PageImpl<>(slice, PageRequest.of(page, size), total);
    }
}
