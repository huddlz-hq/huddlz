@async @database @conn @cover_images
Feature: Group Image Management
  As a group owner
  I want to upload and manage group images
  So that my group has a visual identity

  Background:
    Given the following users exist:
      | email                          | role | display_name |
      | group-image-owner@example.com  | user | Group Owner  |
      | group-image-member@example.com | user | Group Member |
      | group-image-other@example.com  | user | Other User   |

  # ===== Group Creation with Image =====

  Scenario: Owner can see image upload area when creating a group
    Given I am signed in as "group-image-owner@example.com"
    When I visit "/groups/new"
    Then I should see "Cover image"
    And I should see "Drop a 16:9 image"
    And I should see "JPG, PNG, WebP · 5 MB max"

  Scenario: Creating a group without an image
    Given I am signed in as "group-image-owner@example.com"
    When I visit "/groups/new"
    And I fill in "Group name" with "Feature No Image Group"
    And I fill in "Description" with "A group without an image"
    And I select "Saint Augustine, FL, USA" as the group city in "America/New_York"
    And I check "Public group"
    And I click "Create group"
    Then I should see "Group created successfully"
    And I should see "Feature No Image Group"

  Scenario: Creating a group with an image upload
    Given I am signed in as "group-image-owner@example.com"
    When I visit "/groups/new"
    And I fill in "Group name" with "Image Test Group"
    And I fill in "Description" with "A group with an image"
    And I select "Saint Augustine, FL, USA" as the group city in "America/New_York"
    And I upload "test/fixtures/test_image.jpg" to "Cover image"
    Then the cover slot shows the picture as it will appear on the group
    And I should see "Image uploaded"
    When I click "Create group"
    Then I should see "Group created successfully"
    And I should see "Image Test Group"
    And the group "Image Test Group" should have an image

  @new_group_cover_recovery
  Scenario: An owner can recover from an unverifiable upload while creating a group
    Given I am signed in as "group-image-owner@example.com"
    When I visit "/groups/new"
    And I fill in "Group name" with "Recovered Cover Group"
    And I fill in "Description" with "A group with a replacement cover"
    And I select "Saint Augustine, FL, USA" as the group city in "America/New_York"
    And I upload "test/fixtures/test_image.jpg" to "Cover image"
    And the pending group image predates upload ownership tracking
    And I click "Create group"
    Then I should see "The cover could not be saved. Choose the image again."
    And I should not see "Group created successfully"
    When I upload "test/fixtures/test_image.jpg" to "Cover image"
    And I click "Create group"
    Then I should see "Group created successfully"
    And the group "Recovered Cover Group" should have an image

  Scenario Outline: A group cover that cannot be kept is refused with the reason
    Given I am signed in as "group-image-owner@example.com"
    When I visit "/groups/new"
    And I upload "<picture>" to "Cover image"
    Then the cover slot says "<reason>"
    And the cover slot still offers to browse for another

    Examples:
      | picture                            | reason                                                                    |
      | test/fixtures/cut_short.jpg        | That file could not be read as an image.                                  |
      | test/fixtures/too_many_pixels.png  | That picture is too big. Choose one with 50 megapixels or fewer in total. |
      | test/fixtures/too_many_frames.webp | That animation is too long. Choose one with 300 frames or fewer.          |

  Scenario: A file that is not an image is refused inside the cover slot and the form stays usable
    Given I am signed in as "group-image-owner@example.com"
    When I visit "/groups/new"
    And I upload "test/fixtures/corrupt_image.jpg" to "Cover image"
    Then the cover slot says "That file could not be read as an image."
    And the cover slot still offers to browse for another
    When I fill in "Group name" with "Still Usable Group"
    And I fill in "Description" with "The form survived a bad file"
    And I select "Saint Augustine, FL, USA" as the group city in "America/New_York"
    And I click "Create group"
    Then I should see "Group created successfully"
    And the group "Still Usable Group" should not have an image

  Scenario: Canceling a pending image before saving group
    Given I am signed in as "group-image-owner@example.com"
    When I visit "/groups/new"
    And I fill in "Group name" with "Cancel Image Group"
    And I fill in "Description" with "A community choosing its cover image"
    And I select "Saint Augustine, FL, USA" as the group city in "America/New_York"
    And I upload "test/fixtures/test_image.jpg" to "Cover image"
    Then I should see "Image uploaded"
    When I cancel the pending image
    Then I should not see "Image uploaded"
    When I click "Create group"
    Then I should see "Group created successfully"
    And the group "Cancel Image Group" should not have an image

  Scenario: Re-uploading replaces the pending image
    Given I am signed in as "group-image-owner@example.com"
    When I visit "/groups/new"
    And I fill in "Group name" with "Replace Image Group"
    And I upload "test/fixtures/test_image.jpg" to "Cover image"
    Then I should see "Image uploaded"
    When I upload "test/fixtures/test_image.jpg" to "Cover image"
    Then I should see "Image uploaded"
    And there should be only one pending image for the current user

  # ===== Group Editing with Image =====

  Scenario: Owner can see image upload area when editing a group
    Given a public group "Feature Edit Test Group" exists with owner "group-image-owner@example.com"
    And I am signed in as "group-image-owner@example.com"
    When I visit the edit page for group "Feature Edit Test Group"
    Then I should see "Cover image"

  Scenario: Owner can upload a new image for existing group
    Given a public group "Add Image Group" exists with owner "group-image-owner@example.com"
    And I am signed in as "group-image-owner@example.com"
    When I visit the edit page for group "Add Image Group"
    And I upload "test/fixtures/test_image.jpg" to "Cover image"
    Then I should see "New image uploaded. Save to apply."
    When I click "Save Changes"
    Then I should see "Group updated successfully"
    And the group "Add Image Group" should have an image

  Scenario: Owner can replace existing group image
    Given a public group "Replace Image Group" exists with owner "group-image-owner@example.com"
    And the group "Replace Image Group" has an image
    And I am signed in as "group-image-owner@example.com"
    When I visit the edit page for group "Replace Image Group"
    Then I should see "Current image"
    When I upload "test/fixtures/test_image.jpg" to "Cover image"
    Then I preview the replacement cover
    When I click "Save Changes"
    Then I should see "Group updated successfully"
    And I should see the cover I previewed

  Scenario: An owner can discard an unreadable replacement and save with the original cover
    Given a public group "Unreadable Cover Group" exists with owner "group-image-owner@example.com"
    And the group "Unreadable Cover Group" has an image
    And I am signed in as "group-image-owner@example.com"
    When I visit the edit page for group "Unreadable Cover Group"
    And I upload "test/fixtures/corrupt_image.jpg" to "Cover image"
    And I click "Save Changes"
    Then I should see "That file could not be read as an image."
    And I should not see "Group updated successfully"
    When I click "Discard replacement"
    And I click "Save Changes"
    Then I should see "Group updated successfully"
    And I should see the original group cover

  Scenario: A replacement that expired before saving leaves the original group cover visible
    Given a public group "Original Cover Group" exists with owner "group-image-owner@example.com"
    And the group "Original Cover Group" has an image
    And I am signed in as "group-image-owner@example.com"
    When I visit the edit page for group "Original Cover Group"
    And I upload "test/fixtures/test_image.jpg" to "Cover image"
    And my pending group image expires
    And I fill in "Description" with "Changes submitted with the replacement"
    And I click "Save Changes"
    Then I should see "The cover could not be saved. Choose the image again."
    And the edit form should show my saved group cover
    And I should not see "Group updated successfully"
    When I visit the group page for "Original Cover Group"
    Then I should see the original group cover
    And I should not see "Changes submitted with the replacement"

  @correct_cover_edit
  Scenario: Correcting a failed group edit keeps the chosen replacement ready to save
    Given a public group "Corrected Cover Group" exists with owner "group-image-owner@example.com"
    And the group "Corrected Cover Group" has an image
    And I am signed in as "group-image-owner@example.com"
    When I visit the edit page for group "Corrected Cover Group"
    And I upload "test/fixtures/test_image.jpg" to "Cover image"
    Then I preview the replacement cover
    When I fill in "Group Name" with "X"
    And I click "Save Changes"
    Then the edit form should show my saved group cover
    And I should not see "Group updated successfully"
    When I fill in "Group Name" with "Corrected Cover Group"
    And I click "Save Changes"
    Then I should see "Group updated successfully"
    And I should see the cover I previewed

  @concurrent_saved_cover
  Scenario: A failed edit shows the group cover saved since the form was opened
    Given a public group "Concurrent Cover Group" exists with owner "group-image-owner@example.com"
    And the group "Concurrent Cover Group" has an image
    And I am signed in as "group-image-owner@example.com"
    When I visit the edit page for group "Concurrent Cover Group"
    And I upload "test/fixtures/test_image.jpg" to "Cover image"
    And my pending group image expires
    And the owner saves a different cover in another edit
    And I click "Save Changes"
    Then I should see "The cover could not be saved. Choose the image again."
    And the edit form should show the cover from the other edit

  Scenario: Owner can remove existing group image
    Given a public group "Remove Image Group" exists with owner "group-image-owner@example.com"
    And the group "Remove Image Group" has an image
    And a huddl "Group Image Huddl" exists in "Remove Image Group" created by "group-image-owner@example.com"
    And I am signed in as "group-image-owner@example.com"
    When I visit the edit page for group "Remove Image Group"
    Then I should see "Current image"
    When I click the "Remove" button
    Then I should see "Remove this group cover image?"
    And I should see "branded group fallback"
    When I click the "Remove image" button
    Then I should see "Image removed"
    And the group "Remove Image Group" should not have an image
    When I visit the group page for "Remove Image Group"
    Then I should not see the group image
    And I should see the group name "Remove Image Group" in the placeholder
    When I visit "/groups"
    Then I should not see the group image
    When I visit the huddl "Group Image Huddl" page
    Then I should not see an image on the huddl page
    When I visit the edit page for group "Remove Image Group"
    Then I should see "Drop a 16:9 image"

  Scenario: Canceling group image removal preserves the image
    Given a public group "Keep Image Group" exists with owner "group-image-owner@example.com"
    And the group "Keep Image Group" has an image
    And I am signed in as "group-image-owner@example.com"
    When I visit the edit page for group "Keep Image Group"
    And I click the "Remove" button
    Then I should see "Remove this group cover image?"
    When I click the "Keep image" button
    Then I should not see "Remove this group cover image?"
    And the group "Keep Image Group" should have an image

  Scenario: Canceling a pending image shows current image again
    Given a public group "Cancel Replace Group" exists with owner "group-image-owner@example.com"
    And the group "Cancel Replace Group" has an image
    And I am signed in as "group-image-owner@example.com"
    When I visit the edit page for group "Cancel Replace Group"
    And I upload "test/fixtures/test_image.jpg" to "Cover image"
    Then I should see "New image uploaded. Save to apply."
    When I cancel the pending image
    Then I should see "Current image"
    And I should not see "New image uploaded"

  # ===== Group Image Display =====

  Scenario: Group image is displayed on group page
    Given a public group "Display Image Group" exists with owner "group-image-owner@example.com"
    And the group "Display Image Group" has an image
    When I visit the group page for "Display Image Group"
    Then I should see the group image

  Scenario: Group without image shows placeholder with group name
    Given a public group "No Image Display Group" exists with owner "group-image-owner@example.com"
    When I visit the group page for "No Image Display Group"
    Then I should not see the group image
    And I should see the group name "No Image Display Group" in the placeholder

  # ===== Permissions =====

  Scenario: Non-owner cannot upload images for group
    Given a public group "Other Owner Group" exists with owner "group-image-owner@example.com"
    And I am signed in as "group-image-other@example.com"
    When I visit the edit page for group "Other Owner Group"
    Then I should be redirected to the group page

  Scenario: Member cannot upload images for group
    Given a public group "Member Test Group" exists with owner "group-image-owner@example.com"
    And "group-image-member@example.com" is a member of "Member Test Group"
    And I am signed in as "group-image-member@example.com"
    When I visit the edit page for group "Member Test Group"
    Then I should be redirected to the group page

  # ===== Edge Cases =====

  Scenario: Form validation errors preserve pending image
    Given I am signed in as "group-image-owner@example.com"
    When I visit "/groups/new"
    And I upload "test/fixtures/test_image.jpg" to "Cover image"
    Then I should see "Image uploaded"
    When I click "Create group"
    Then I should see "is required"
    And I should see "Image uploaded"

  Scenario: Navigating away leaves orphaned pending image for cleanup
    Given I am signed in as "group-image-owner@example.com"
    When I visit "/groups/new"
    And I upload "test/fixtures/test_image.jpg" to "Cover image"
    Then I should see "Image uploaded"
    When I visit "/groups"
    Then there should be an orphaned pending image
