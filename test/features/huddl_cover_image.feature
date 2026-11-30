@async @database @conn @cover_images
Feature: Huddl Image Management
  As a group owner or organizer
  I want to upload images for huddlz
  So that my huddlz have visual identity

  Background:
    Given the following users exist:
      | email                                   | role | display_name |
      | owner+huddl-cover-image@example.com     | user | Group Owner  |
      | organizer+huddl-cover-image@example.com | user | Organizer    |
      | member+huddl-cover-image@example.com    | user | Group Member |

  # ===== Huddl Creation with Image =====

  Scenario: Owner can see image upload area when creating a huddl
    Given a public group "Cover Image Tech Meetup" exists with owner "owner+huddl-cover-image@example.com"
    And I am signed in as "owner+huddl-cover-image@example.com"
    When I visit the new huddl page for group "Cover Image Tech Meetup"
    Then I should see "Cover image"
    And I should see "Drop a 16:9 image"

  Scenario: Creating a huddl without an image falls back to group image
    Given a public group "Cover Image Tech Meetup" exists with owner "owner+huddl-cover-image@example.com"
    And the group "Cover Image Tech Meetup" has an image
    And I am signed in as "owner+huddl-cover-image@example.com"
    When I visit the new huddl page for group "Cover Image Tech Meetup"
    And I fill in the huddl form with:
      | Field             | Value                |
      | Title             | Code Review Session  |
      | Description       | Weekly code review   |
      | Huddl Type        | In-Person            |
      | Physical Location | Conference Room A    |
      | Start Date & Time | tomorrow at 10:00 AM |
      | End Date & Time   | tomorrow at 11:00 AM |
    And I submit the form
    Then I should see "Huddl created successfully"
    And the huddl "Code Review Session" should be 60 minutes long
    And the huddl "Code Review Session" should use the group image

  Scenario Outline: A huddl cover that cannot be kept is refused with the reason
    Given a public group "Cover Image Tech Meetup" exists with owner "owner+huddl-cover-image@example.com"
    And I am signed in as "owner+huddl-cover-image@example.com"
    When I visit the new huddl page for group "Cover Image Tech Meetup"
    And I upload "<picture>" to "Cover image"
    Then the cover slot says "<reason>"

    Examples:
      | picture                            | reason                                                                    |
      | test/fixtures/cut_short.jpg        | That file could not be read as an image.                                  |
      | test/fixtures/too_many_pixels.png  | That picture is too big. Choose one with 50 megapixels or fewer in total. |
      | test/fixtures/too_many_frames.webp | That animation is too long. Choose one with 300 frames or fewer.          |

  Scenario: Creating a huddl with its own image
    Given a public group "Cover Image Tech Meetup" exists with owner "owner+huddl-cover-image@example.com"
    And the group "Cover Image Tech Meetup" has an image
    And I am signed in as "owner+huddl-cover-image@example.com"
    When I visit the new huddl page for group "Cover Image Tech Meetup"
    And I upload "test/fixtures/test_image.jpg" to "Cover image"
    Then I should see "Image uploaded"
    When I fill in the huddl form with:
      | Field             | Value               |
      | Title             | Workshop            |
      | Description       | Hands-on workshop   |
      | Huddl Type        | In-Person           |
      | Physical Location | Lab                 |
      | Start Date & Time | tomorrow at 2:00 PM |
      | End Date & Time   | tomorrow at 4:00 PM |
    And I submit the form
    Then I should see "Huddl created successfully"
    And the huddl "Workshop" should have its own image

  Scenario: An expired cover can be reselected while creating a huddl
    Given a public group "Cover Image Tech Meetup" exists with owner "owner+huddl-cover-image@example.com"
    And I am signed in as "owner+huddl-cover-image@example.com"
    When I visit the new huddl page for group "Cover Image Tech Meetup"
    And I upload "test/fixtures/test_image.jpg" to "Cover image"
    And I fill in the huddl form with:
      | Field             | Value                    |
      | Title             | Cover Retry              |
      | Huddl Type        | Virtual                  |
      | Virtual Link      | https://meet.example.com |
      | Start Date & Time | tomorrow at 2:00 PM      |
      | End Date & Time   | tomorrow at 4:00 PM      |
    And my pending huddl cover expires
    And I submit the form
    Then I should see "The cover could not be saved. Choose the image again."
    When I click the "Remove" button
    And I upload "test/fixtures/test_image.jpg" to "Cover image"
    And I submit the form
    Then I should see "Huddl created successfully"
    And the huddl "Cover Retry" should have its own image

  # ===== Huddl Editing with Image =====

  Scenario: Owner can see image upload area when editing a huddl
    Given a public group "Cover Image Tech Meetup" exists with owner "owner+huddl-cover-image@example.com"
    And the following huddl exists in "Cover Image Tech Meetup":
      | title          | description | event_type | physical_location | creator                             |
      | Existing Huddl | Test desc   | in_person  | Test Location     | owner+huddl-cover-image@example.com |
    And I am signed in as "owner+huddl-cover-image@example.com"
    When I visit the edit page for huddl "Existing Huddl"
    Then I should see "Cover image"
    And I should see "Drop a 16:9 image"

  Scenario: Owner can replace the cover of an existing huddl
    Given a public group "Cover Image Tech Meetup" exists with owner "owner+huddl-cover-image@example.com"
    And the following huddl exists in "Cover Image Tech Meetup":
      | title     | description | event_type | physical_location | creator                             |
      | Add Image | Test desc   | in_person  | Test Location     | owner+huddl-cover-image@example.com |
    And the huddl "Add Image" has an image
    And I am signed in as "owner+huddl-cover-image@example.com"
    When I visit the edit page for huddl "Add Image"
    And I upload "test/fixtures/test_image.jpg" to "Cover image"
    Then I preview the replacement cover
    When I click "Save changes"
    Then I should see "Huddl updated successfully"
    And I should see the cover I previewed

  Scenario: A huddl keeps its cover when the replacement expires before saving
    Given a public group "Cover Image Tech Meetup" exists with owner "owner+huddl-cover-image@example.com"
    And a huddl "Original Cover Huddl" exists in "Cover Image Tech Meetup" created by "owner+huddl-cover-image@example.com"
    And the huddl "Original Cover Huddl" has an image
    And I am signed in as "owner+huddl-cover-image@example.com"
    When I visit the edit page for huddl "Original Cover Huddl"
    And I upload "test/fixtures/test_image.jpg" to "Cover image"
    And my pending huddl cover expires
    And I click "Save changes"
    Then I should see "The cover could not be saved. Choose the image again."
    And the edit form should show my saved huddl cover
    And I should not see "Huddl updated successfully"
    When I visit the huddl page for "Original Cover Huddl"
    Then I should see the original huddl cover

  Scenario: Owner can remove existing huddl image to fallback to group
    Given a public group "Cover Image Tech Meetup" exists with owner "owner+huddl-cover-image@example.com"
    And the group "Cover Image Tech Meetup" has an image
    And the following huddl exists in "Cover Image Tech Meetup":
      | title        | description | event_type | physical_location | creator                             |
      | Remove Image | Test desc   | in_person  | Test Location     | owner+huddl-cover-image@example.com |
    And the huddl "Remove Image" has an image
    And I am signed in as "owner+huddl-cover-image@example.com"
    When I visit the edit page for huddl "Remove Image"
    Then I should see "Current image"
    When I click the "Remove" button
    Then I should see "Image removed"
    And the huddl "Remove Image" should use the group image

  # ===== Organizer Permissions =====

  Scenario: Organizer can upload images for huddl
    Given a public group "Cover Image Tech Meetup" exists with owner "owner+huddl-cover-image@example.com"
    And "organizer+huddl-cover-image@example.com" is an organizer of "Cover Image Tech Meetup"
    And I am signed in as "organizer+huddl-cover-image@example.com"
    When I visit the new huddl page for group "Cover Image Tech Meetup"
    And I upload "test/fixtures/test_image.jpg" to "Cover image"
    Then I should see "Image uploaded"
    When I fill in the huddl form with:
      | Field             | Value                    |
      | Title             | Organizer Huddl          |
      | Description       | Created by organizer     |
      | Huddl Type        | Virtual                  |
      | Virtual Link      | https://meet.example.com |
      | Start Date & Time | tomorrow at 3:00 PM      |
      | End Date & Time   | tomorrow at 4:00 PM      |
    And I submit the form
    Then I should see "Huddl created successfully"
    And the huddl "Organizer Huddl" should have its own image

  # ===== Image Display Fallback =====

  Scenario: Huddl without image displays group image on show page
    Given a public group "Cover Image Tech Meetup" exists with owner "owner+huddl-cover-image@example.com"
    And the group "Cover Image Tech Meetup" has an image
    And the following huddl exists in "Cover Image Tech Meetup":
      | title          | description | event_type | physical_location | creator                             |
      | No Image Huddl | Test desc   | in_person  | Test Location     | owner+huddl-cover-image@example.com |
    When I visit the huddl page for "No Image Huddl"
    Then I should see the group fallback image

  Scenario: Huddl with image displays its own image
    Given a public group "Cover Image Tech Meetup" exists with owner "owner+huddl-cover-image@example.com"
    And the group "Cover Image Tech Meetup" has an image
    And the following huddl exists in "Cover Image Tech Meetup":
      | title     | description | event_type | physical_location | creator                             |
      | Has Image | Test desc   | in_person  | Test Location     | owner+huddl-cover-image@example.com |
    And the huddl "Has Image" has an image
    When I visit the huddl page for "Has Image"
    Then I should see the huddl image

  Scenario: Huddl without image and no group image shows placeholder
    Given a public group "No Images Group" exists with owner "owner+huddl-cover-image@example.com"
    And the following huddl exists in "No Images Group":
      | title       | description | event_type | physical_location | creator                             |
      | Placeholder | Test desc   | in_person  | Test Location     | owner+huddl-cover-image@example.com |
    When I visit the huddl page for "Placeholder"
    Then I should not see an image on the huddl page

  # ===== Member Permissions =====

  Scenario: Regular member cannot edit huddl images
    Given a public group "Cover Image Tech Meetup" exists with owner "owner+huddl-cover-image@example.com"
    And "member+huddl-cover-image@example.com" is a member of "Cover Image Tech Meetup"
    And the following huddl exists in "Cover Image Tech Meetup":
      | title       | description | event_type | physical_location | creator                             |
      | Member Test | Test desc   | in_person  | Test Location     | owner+huddl-cover-image@example.com |
    And I am signed in as "member+huddl-cover-image@example.com"
    When I visit the edit page for huddl "Member Test"
    Then I should be redirected away from the edit page
